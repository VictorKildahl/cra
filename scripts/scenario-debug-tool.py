#!/usr/bin/env python3
"""scenario-debug-tool.py <data folder> <label> [hold]: a developer's tool that debugs Cra (#2427), for scenario.sh.

Finds Chromium's DevToolsActivePort in the data folder, opens its browser WebSocket as Playwright and the Chrome DevTools
MCP server do, and asks for the browser's version. Prints "debug tool <label>: connected <product>", "refused <status>" or
"no server"; with `hold` it stays connected until Cra ends the connection, then prints "closed".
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
        body = json.dumps({"id": 1, "method": "Browser.getVersion"}).encode()
        mask = os.urandom(4)
        sock.sendall(bytes([0x81, 0x80 | len(body)]) + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(body)))
        say("connected " + json.loads(read_message(sock))["result"]["product"])
        if "hold" in sys.argv[3:]:
            sock.settimeout(None)
            while sock.recv(65536):
                pass
            say("closed")
    except (EOFError, OSError):
        say("closed")


main()
