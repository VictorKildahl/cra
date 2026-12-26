#!/usr/bin/env python3
"""scenario-debug-tool.py <data folder> <label> [hold|worker]: a developer's tool that debugs Cra (#2427), for scenario.sh.

Finds Chromium's DevToolsActivePort in the data folder, opens its browser WebSocket as Playwright and the Chrome DevTools
MCP server do, and asks for the browser's version. Prints "debug tool <label>: connected <product>", "refused <status>" or
"no server"; with `hold` it stays connected until Cra ends the connection, then prints "closed". With `worker` it attaches
to the page's shared worker ("worker attached"), waits for the worker to end ("worker ended"), and then attaches to it again
and to every target, as a tool that starts over does ("worker again: <Chromium's answer>", "every target: <its answer>").
"""
import base64
import json
import os
import pathlib
import socket
import struct
import sys
import time


def say(text):
    print(f"debug tool {sys.argv[2]}: {text}", flush=True)


def port_file(data):
    for _ in range(50):
        found = next(pathlib.Path(data).rglob("DevToolsActivePort"), None)
        lines = found.read_text().split() if found else []
        if len(lines) == 2:
            return int(lines[0]), lines[1]
        time.sleep(0.1)
    return None


def read_exactly(sock, count):
    data = b""
    while len(data) < count:
        part = sock.recv(count - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def read_message(sock):
    _, size = read_exactly(sock, 2)
    size &= 0x7F
    if size == 126:
        size = struct.unpack(">H", read_exactly(sock, 2))[0]
    elif size == 127:
        size = struct.unpack(">Q", read_exactly(sock, 8))[0]
    return read_exactly(sock, size)


def send(sock, message):
    body = json.dumps(message).encode()
    size = bytes([0x80 | len(body)]) if len(body) < 126 else bytes([0x80 | 126]) + struct.pack(">H", len(body))
    mask = os.urandom(4)
    sock.sendall(b"\x81" + size + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(body)))


def follow_worker(sock):
    count = 100

    def ask(method, **params):
        nonlocal count
        count += 1
        send(sock, {"id": count, "method": method, "params": params})
        while True:
            message = json.loads(read_message(sock))
            if message.get("id") == count:
                return message

    def answer(message):
        return message["error"]["message"] if "error" in message else "ok"

    worker = None
    for _ in range(50):
        targets = ask("Target.getTargets", filter=[{}])["result"]["targetInfos"]
        worker = next((t["targetId"] for t in targets if t["type"] == "shared_worker"), None)
        if worker:
            break
        time.sleep(0.2)
    if not worker:
        return say("no shared worker")
    say("worker attached " + answer(ask("Target.attachToTarget", targetId=worker, flatten=True)))
    while json.loads(read_message(sock)).get("method") != "Inspector.targetCrashed":
        pass
    say("worker ended")
    say("worker again: " + answer(ask("Target.attachToTarget", targetId=worker, flatten=True)))
    say("every target: " + answer(ask("Target.setAutoAttach", autoAttach=True, waitForDebuggerOnStart=False, flatten=True,
                                      filter=[{"type": "tab", "exclude": True}, {}])))


def exercise_targets(sock, close_browser=False):
    count = 200

    def ask(method, **params):
        nonlocal count
        count += 1
        send(sock, {"id": count, "method": method, "params": params})
        while True:
            message = json.loads(read_message(sock))
            if message.get("id") == count:
                if "error" in message:
                    raise RuntimeError(f"{method}: {message['error']}")
                return message.get("result", {})

    try:
        t1 = ask("Target.createTarget", url="about:blank")["targetId"]
        ask("Target.activateTarget", targetId=t1)
        ctx = ask("Target.createBrowserContext")["browserContextId"]
        t2 = ask("Target.createTarget", url="about:blank", browserContextId=ctx)["targetId"]
        ask("Target.activateTarget", targetId=t2)
        ask("Target.closeTarget", targetId=t2)
        ask("Target.closeTarget", targetId=t1)
        ask("Target.disposeBrowserContext", browserContextId=ctx)
        say("targets ok")
        if close_browser:
            count += 1
            send(sock, {"id": count, "method": "Browser.close"})
            try:
                while True:
                    if json.loads(read_message(sock)).get("id") == count:
                        break
            except (EOFError, OSError):
                pass
            say("close sent")
    except Exception as exc:
        say(f"targets error: {exc}")


def main():
    server = port_file(sys.argv[1])
    if not server:
        return say("no server")
    port, path = server
    try:
        sock = socket.create_connection(("127.0.0.1", port), timeout=120)
    except OSError:
        return say("no server")
    key = base64.b64encode(os.urandom(16)).decode()
    sock.sendall((f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                  f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    say("asks")
    try:
        head = b""
        while not head.endswith(b"\r\n\r\n"):
            head += read_exactly(sock, 1)
        status = head.split()[1].decode()
        if status != "101":
            return say(f"refused {status}")
        send(sock, {"id": 1, "method": "Browser.getVersion"})
        say("connected " + json.loads(read_message(sock))["result"]["product"])
        if "worker" in sys.argv[3:]:
            follow_worker(sock)
        if "targets" in sys.argv[3:] or "targets-close" in sys.argv[3:]:
            exercise_targets(sock, close_browser="targets-close" in sys.argv[3:])
        if "hold" in sys.argv[3:]:
            sock.settimeout(None)
            while sock.recv(65536):
                pass
            say("closed")
    except (EOFError, OSError):
        say("closed")


main()
