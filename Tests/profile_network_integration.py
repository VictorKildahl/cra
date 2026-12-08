#!/usr/bin/env python3
"""Real-app checks for per-profile network and emulation settings.

Three normal sidebar tabs in three profiles stay open at once: Home uses Cra's default connection, Work uses a local HTTP
proxy and Socks uses a local SOCKS5 proxy. The proxies are controlled fixtures that answer the
request themselves, so no traffic leaves the machine; both profiles use <-loopback> only because
the fixture endpoint is a loopback server.

    python3 Tests/profile_network_integration.py --app build/Cra.app
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import tempfile
import threading
import time
import uuid

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/Cra.app")
options = parser.parse_args()
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    executable = app / "Contents/MacOS" / plistlib.load(file)["CFBundleExecutable"]
folder = Path(tempfile.mkdtemp(prefix="cra-network-profiles-", dir="/tmp"))
data = folder / "data"
data.mkdir()
commands = folder / "commands"
commands.touch()
socket_path = data / "mcp.sock"
checks = []

def check(name, condition, detail=None):
    assert condition, name + (": " + json.dumps(detail, default=str)[:900] if detail is not None else "")
    checks.append(name)
    print("PASS " + name, flush=True)

def eventually(predicate, timeout=15):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            return result
        time.sleep(.1)
    raise AssertionError("Condition timed out")

class DirectHandler(__import__("http.server").server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = ("direct:" + self.path).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass

import http.server
direct_server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), DirectHandler)
threading.Thread(target=direct_server.serve_forever, daemon=True).start()
direct_port = direct_server.server_port

http_log = []
http_lock = threading.Lock()
class HTTPProxyHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_CONNECT(self):
        with http_lock:
            http_log.append({"connect": self.path})
        self.send_error(502)
        self.close_connection = True
    def do_GET(self):
        with http_lock:
            http_log.append({"host": self.headers.get("Host", ""), "path": self.path,
                             "accept_language": self.headers.get("Accept-Language", "")})
        body = ("http-proxy:" + self.path).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass
http_server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), HTTPProxyHandler)
threading.Thread(target=http_server.serve_forever, daemon=True).start()
http_port = http_server.server_port

socks_log = []
socks_lock = threading.Lock()

def recv_exact(conn, count):
    data = b""
    while len(data) < count:
        part = conn.recv(count - len(data))
        if not part:
            raise ConnectionError("socket closed")
        data += part
    return data

def recv_until_null(conn):
    data = b""
    while not data.endswith(b"\0"):
        data += recv_exact(conn, 1)
    return data[:-1]

def read_http_request(conn):
    conn.settimeout(8)
    data = b""
    while b"\r\n\r\n" not in data:
        part = conn.recv(4096)
        if not part:
            raise ConnectionError("no HTTP request in tunnel")
        data += part
        if len(data) > 65536:
            raise ConnectionError("oversize HTTP request")
    return data

def socks5_client(conn):
    try:
        version, methods = recv_exact(conn, 2)
        if version != 5:
            return
        recv_exact(conn, methods)
        conn.sendall(b"\x05\x00")
        header = recv_exact(conn, 4)
        if header[1] != 1:
            conn.sendall(b"\x05\x07\x00\x01\x00\x00\x00\x00\x00\x00")
            return
        atyp = header[3]
        if atyp == 1:
            host = socket.inet_ntoa(recv_exact(conn, 4))
        elif atyp == 3:
            host = recv_exact(conn, recv_exact(conn, 1)[0]).decode("idna")
        elif atyp == 4:
            host = socket.inet_ntop(socket.AF_INET6, recv_exact(conn, 16))
        else:
            return
        port = int.from_bytes(recv_exact(conn, 2), "big")
        conn.sendall(b"\x05\x00\x00\x01\x00\x00\x00\x00\x00\x00")
        with socks_lock:
            socks_log.append({"connect": host + ":" + str(port)})
        request = read_http_request(conn)
        first = request.split(b"\r\n", 1)[0].decode("latin1")
        path = first.split(" ")[1] if " " in first else ""
        headers = {}
        for line in request.split(b"\r\n")[1:]:
            if b":" in line:
                name, value = line.split(b":", 1)
                headers[name.decode("latin1").lower()] = value.strip().decode("latin1")
        with socks_lock:
            socks_log.append({"host": host, "port": port, "path": path,
                              "accept_language": headers.get("accept-language", "")})
        body = ("socks5:" + path).encode()
        response = (b"HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\n"
                    + b"Content-Length: " + str(len(body)).encode() + b"\r\nConnection: close\r\n\r\n" + body)
        conn.sendall(response)
    except (ConnectionError, OSError, UnicodeError, ValueError):
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass

def socks5_server():
    listener = socket.socket()
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    socks5_server.port = listener.getsockname()[1]
    while True:
        conn, _ = listener.accept()
        threading.Thread(target=socks5_client, args=(conn,), daemon=True).start()
socks5_server.port = 0
threading.Thread(target=socks5_server, daemon=True).start()

def held_tcp_port():
    listener = socket.socket()
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    return listener, listener.getsockname()[1]

http_connect_listener, http_connect_port = held_tcp_port()
socks_connect_listener, socks_connect_port = held_tcp_port()
for _ in range(50):
    if socks5_server.port:
        break
    time.sleep(.02)
assert socks5_server.port

work = str(uuid.uuid4()).upper()
socks = str(uuid.uuid4()).upper()
theme = {"colors": ["#8389FF", "#8389FF"], "intensity": 0.5, "noise": 0.0,
         "appearance": "light", "accent": "#8389FF", "solid": True, "key": ["#8389FF"]}
sidebar = {"version": 1, "spaceOrder": [], "spaces": [], "items": [],
           "profiles": [{"id": work, "name": "Work"}, {"id": socks, "name": "Socks"}]}
for title, profile in (("Home", None), ("Work", work), ("Socks", socks)):
    space_id = str(uuid.uuid4()).upper()
    space = {"id": space_id, "title": title, "emoji": "", "theme": theme, "createdAt": "2026-12-04T09:00:00Z"}
    if profile:
        space["profileID"] = profile
    for kind in ("favorites", "pinned", "today"):
        container = str(uuid.uuid4()).upper()
        space[kind + "ContainerID"] = container
        sidebar["items"].append({"id": container, "children": [], "isUnread": False, "createdAt": space["createdAt"],
                                 "data": {"container": {"_0": {kind: {"spaceID": space_id}}}}})
    sidebar["spaceOrder"].append(space_id)
    sidebar["spaces"].append(space)
(data / "sidebar.json").write_text(json.dumps(sidebar))
(data / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True,
                                                "autoArchiveEnabled": False}))

def network_record(proxy):
    record = {"version": 1, "proxyManaged": True, "proxy": proxy}
    return record
networks = {
    work.lower(): network_record({"scheme": "http", "host": "127.0.0.1", "port": http_port,
                                  "bypassList": ["<-loopback>"]}),
    socks.lower(): network_record({"scheme": "socks5", "host": "127.0.0.1", "port": socks5_server.port,
                                   "bypassList": ["<-loopback>"]}),
}

(data / "profile-network.json").write_text(json.dumps(networks))

environment = dict(os.environ, CRA_DATA_DIR=str(data), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1")
log = (folder / "browser.log").open("ab")
process = subprocess.Popen([str(executable), "-mcpEnabled", "YES", "-mcpApprovesAgents", "YES", "-mcpAllowsScripts", "YES"],
                           env=environment, stdout=log, stderr=log)

def listening():
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.connect(str(socket_path))
        return True
    except OSError:
        return False

class Client:
    def __init__(self):
        self.proc = subprocess.Popen([str(executable), "--mcp", str(socket_path)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.next_id = 0
        assert "result" in self.call("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                                    "clientInfo": {"name": "network-profile-agent", "version": "1"}})
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()
    def call(self, method, params=None):
        self.next_id += 1
        message = {"jsonrpc": "2.0", "id": self.next_id, "method": method}
        if params is not None:
            message["params"] = params
        self.proc.stdin.write(json.dumps(message).encode() + b"\n")
        self.proc.stdin.flush()
        line = self.proc.stdout.readline()
        assert line, "MCP bridge ended"
        return json.loads(line)
    def tool(self, tool_name, /, **arguments):
        return self.call("tools/call", {"name": tool_name, "arguments": arguments})
    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=10)

def value(response):
    assert "result" in response and not response["result"]["isError"], response
    return json.loads(response["result"]["content"][0]["text"])

def failure(response):
    return response.get("error", {}).get("message") or (response["result"]["isError"] and response["result"]["content"][0]["text"])

def command(line):
    with commands.open("a") as file:
        file.write(line + "\n")

try:
    eventually(listening, timeout=40)
    agent = Client()
    def ready(tab):
        return not failure(agent.tool("page_wait", tabId=tab, selector="body", state="visible", timeoutMs=1000))
    def js(tab, expression):
        return value(agent.tool("page_evaluate", tabId=tab, expression=expression))["result"].get("value")

    base = "http://127.0.0.1:" + str(direct_port)
    tabs = {}
    for space, marker in (("Home", "direct"), ("Work", "http"), ("Socks", "socks")):
        tabs[marker] = value(agent.tool("tab_open", url=base + "/" + marker, space=space))["tabId"]
    for tab in tabs.values():
        eventually(lambda tab=tab: ready(tab), timeout=30)

    # Chromium loads a non-default profile asynchronously. Re-navigate each page that stays
    # open until its behavior shows the profile's own context, rather than depending on the
    # startup timing of a profile load.
    def navigate_until(marker, expected):
        deadline = time.monotonic() + 30
        attempt = 0
        while time.monotonic() < deadline:
            attempt += 1
            value(agent.tool("page_navigate", tabId=tabs[marker], url=base + "/" + marker + "?attempt=" + str(attempt)))
            eventually(lambda tab=tabs[marker]: ready(tab), timeout=10)
            text = js(tabs[marker], "document.body.textContent")
            if text.startswith(expected):
                return text
        raise AssertionError(marker + " never used its configured network context")

    direct_text = navigate_until("direct", "direct:/direct")
    http_text = navigate_until("http", "http-proxy:")
    socks_text = navigate_until("socks", "socks5:/socks")
    check("three profiles are open at once", len(set(tabs.values())) == 3, tabs)
    check("the default profile reaches the fixture directly", direct_text.startswith("direct:/direct"), direct_text)
    check("the HTTP profile's page is answered through its HTTP proxy", http_text.startswith("http-proxy:"), http_text)
    check("the SOCKS profile's page is answered through its SOCKS5 proxy", socks_text.startswith("socks5:/socks"), socks_text)
    check("the HTTP proxy saw only the HTTP profile's request",
          any("/http" in row.get("path", "") for row in http_log)
          and not any("/direct" in row.get("path", "") or "/socks" in row.get("path", "") for row in http_log), http_log)
    check("the SOCKS proxy saw only the SOCKS profile's request",
          any(row.get("path", "").startswith("/socks") and row.get("port") == direct_port for row in socks_log)
          and not any(row.get("path", "").startswith(("/direct", "/http")) for row in socks_log), socks_log)

    # HTTPS pages use CONNECT rather than an absolute-URI GET. The loopback endpoints need not
    # complete TLS: the controlled proxy's connect log is enough to prove which network context
    # Chromium chose, without weakening certificate validation or installing a test trust root.
    http_connect = "127.0.0.1:" + str(http_connect_port)
    socks_connect = "127.0.0.1:" + str(socks_connect_port)
    # The fixture deliberately refuses the tunnel, so the navigation itself is expected to fail;
    # the assertion below is on the proxy-visible CONNECT, not page success.
    agent.tool("page_navigate", tabId=tabs["http"], url="https://" + http_connect + "/probe")
    agent.tool("page_navigate", tabId=tabs["socks"], url="https://" + socks_connect + "/probe")
    eventually(lambda: any(row.get("connect") == http_connect for row in http_log), timeout=10)
    eventually(lambda: any(row.get("connect") == socks_connect for row in socks_log), timeout=10)
    check("HTTPS destinations use their profile's HTTP CONNECT or SOCKS tunnel",
          any(row.get("connect") == http_connect for row in http_log)
          and not any(row.get("connect") == socks_connect for row in http_log)
          and any(row.get("connect") == socks_connect for row in socks_log)
          and not any(row.get("connect") == http_connect for row in socks_log),
          {"http": http_log, "socks": socks_log})

    agent.close()
    command("cra://debug?quit=1")
    check("Cra quits cleanly", process.wait(timeout=20) == 0)
    print("ALL " + str(len(checks)) + " CHECKS PASSED", flush=True)
finally:
    if process.poll() is None:
        command("cra://debug?quit=1")
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
    direct_server.shutdown()
    http_server.shutdown()
    http_connect_listener.close()
    socks_connect_listener.close()
    print("ARTIFACT " + str(folder), flush=True)
