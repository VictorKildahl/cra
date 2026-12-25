#!/usr/bin/env python3
"""Real-app checks for page_wait event=…: console, response, dialog, download and closed, over MCP and from the `cra`
command. Uses a temporary profile and a local HTTP fixture only, and keeps Cra behind other apps.

    python3 Tests/mcp_events.py --app build/Cra.app
"""
import argparse
import http.server
import json
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import tempfile
import threading
import time

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/Cra.app")
options = parser.parse_args()
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    executable = app / "Contents/MacOS" / plistlib.load(file)["CFBundleExecutable"]
# Short: a Unix socket path holds at most 104 bytes.
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-ev-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
downloads = folder / "downloads"
downloads.mkdir()
commands = folder / "commands"
commands.touch()
socket_path = profile / "mcp.sock"
checks = []

PAGE = b"""<!doctype html><title>Events</title><h1>Events ready</h1>
<button id=log onclick="console.log('saved now')">Log</button>
<button id=late onclick="setTimeout(() => console.error('late boom'), 700)">Late</button>
<button id=two onclick="fetch('/api/slow'); fetch('/api/fast')">Two</button>
<button id=ask onclick="setTimeout(() => confirm('Delete it?'), 700)">Ask</button>
<a id=file href="/file.bin" download>File</a>
<script>console.log('saved at load')</script>"""


class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        kind, body, headers = "text/html", PAGE, {}
        if self.path.startswith("/api/"):
            time.sleep(1 if "slow" in self.path else 0.1)
            kind, body = "application/json", b'{"ok":true}'
        elif self.path.startswith("/file.bin"):
            kind, body = "application/octet-stream", b"x" * 2048
            headers = {"Content-Disposition": 'attachment; filename="private-name.bin"'}
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for name, text in headers.items():
            self.send_header(name, text)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=server.serve_forever, daemon=True).start()
url = "http://127.0.0.1:" + str(server.server_port)


def check(name, condition, detail=None):
    assert condition, f"{name}: {detail}"
    checks.append(name)
    print("PASS " + name, flush=True)


def eventually(predicate, timeout=20):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        found = predicate()
        if found:
            return found
        time.sleep(0.1)
    raise AssertionError("condition not met in time")


def listening():
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.connect(str(socket_path))
        return True
    except OSError:
        return False


class Client:
    def __init__(self, name):
        self.proc = subprocess.Popen([str(executable), "--mcp", str(socket_path)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.next_id = 0
        self.call("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": name, "version": "1"}})
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()

    def call(self, method, params):
        self.next_id += 1
        self.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params}).encode() + b"\n")
        self.proc.stdin.flush()
        return json.loads(self.proc.stdout.readline())

    def tool(self, tool_name, /, **arguments):
        return self.call("tools/call", {"name": tool_name, "arguments": arguments})["result"]

    def value(self, tool_name, /, **arguments):
        result = self.tool(tool_name, **arguments)
        assert not result["isError"], result
        return json.loads(result["content"][0]["text"])

    def failure(self, tool_name, /, **arguments):
        result = self.tool(tool_name, **arguments)
        assert result["isError"], result
        return result

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=10)


environment = dict(os.environ, CRA_DATA_DIR=str(profile), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1",
                   CRA_AGENT_CONFIG_HOME=str(folder / "home"), CRA_TEST_DOWNLOADS_DIR=str(downloads))
environment.pop("CRA_SESSION", None)
log = (folder / "browser.log").open("ab")
process = subprocess.Popen([str(executable), "-mcpEnabled", "YES", "-mcpAllowsScripts", "YES"], env=environment, stdout=log, stderr=log)
try:
    eventually(listening, timeout=60)
    with commands.open("a") as file:
        file.write("cra://debug?mcpApprovesAgents=on\n")
    agent = Client("events-agent")
    eventually(lambda: not agent.tool("tabs_list")["isError"])
    tab = agent.value("tab_open", url=url + "/", captureNetwork=True)["tabId"]
    agent.value("page_wait", tabId=tab, text="Events ready")

    # Click first, wait second: the message is logged before the wait starts, and before the console was ever on.
    agent.value("page_click", tabId=tab, selector="#log")
    time.sleep(0.3)
    logged = agent.value("page_wait", tabId=tab, event="console", match="SAVED")
    check("a console message logged before the wait counts from the click, not from page load",
          logged["status"] == "matched" and logged["entry"]["text"] == "saved now", logged)
    again = agent.failure("page_wait", tabId=tab, event="console", match="saved", timeoutMs=300)
    check("each message is reported once, and a timeout names the event",
          again["structuredContent"]["wait"]["unmet"] == "event" and again["structuredContent"]["error"]["code"] == "timed_out", again)
    agent.value("page_click", tabId=tab, selector="#late")
    late = agent.value("page_wait", tabId=tab, event="console", level="error")
    check("a message logged during the wait ends it", late["entry"]["text"] == "late boom", late)

    agent.value("page_click", tabId=tab, selector="#two", changes=False)
    slow = agent.value("page_wait", tabId=tab, event="response", match="/api/slow")
    fast = agent.value("page_wait", tabId=tab, event="response", match="/api/fast")
    check("two responses to one click are both found, in either order",
          slow["response"]["status"] == fast["response"]["status"] == "200" and slow["response"]["id"] != fast["response"]["id"], (slow, fast))
    body = agent.value("page_network", tabId=tab, id=slow["response"]["id"], body=True)
    check("a response's id opens it in page_network, body included", '"ok"' in body.get("responseBody", ""), body)

    agent.value("page_click", tabId=tab, selector="#ask")
    asked = agent.value("page_wait", tabId=tab, event="dialog", match="delete")
    check("a dialog ends the wait", asked["dialog"]["type"] == "confirm" and asked["dialog"]["message"] == "Delete it?", asked)
    blocked = agent.failure("page_wait", tabId=tab, event="console", timeoutMs=5000)
    check("waiting for something else behind a dialog says so at once", "page_dialog" in blocked["content"][0]["text"], blocked)
    agent.value("page_dialog", tabId=tab, action="dismiss")

    batch = agent.tool("page_batch", tabId=tab, steps=[
        {"tool": "page_click", "arguments": {"selector": "#log"}},
        {"tool": "page_wait", "arguments": {"event": "console", "match": "saved"}}])
    check("a click and its wait work in one page_batch", not batch["isError"] and "saved now" in json.dumps(batch["content"]), batch)

    agent.value("page_click", tabId=tab, selector="#file")
    saved = agent.value("page_wait", tabId=tab, event="download", timeoutMs=20000)
    check("a sidebar tab's download tells only how it ended",
          saved["download"] == {"status": "completed"} and "private-name" not in json.dumps(saved), saved)

    # Under load Chromium's own "finished" comes late, and the window ends the download from its file (#1948): that
    # report comes from no tab, and the agent waiting on the tab was never told.
    with commands.open("a") as file:
        file.write("cra://debug?downloadFinishLate=60\n")
    time.sleep(0.5)
    agent.value("page_click", tabId=tab, selector="#file")
    late = agent.value("page_wait", tabId=tab, event="download", timeoutMs=25000)
    check("a download Chromium reports late still ends the wait", late["download"] == {"status": "completed"}, late)
    with commands.open("a") as file:
        file.write("cra://debug?downloadFinishLate=0\n")

    hidden = agent.value("tab_open", url=url + "/?hidden", windowless=True)["tabId"]
    none = agent.failure("page_wait", tabId=hidden, event="download", timeoutMs=300)
    check("a windowless tab without a download says so", "No page_download" in none["content"][0]["text"], none)
    started = agent.value("page_download", tabId=hidden, url=url + "/file.bin")
    done = agent.value("page_wait", tabId=hidden, event="download")
    check("page_download is waited for instead of polled", done["download"]["downloadId"] == started["downloadId"]
          and done["download"]["status"] == "completed" and Path(done["download"]["path"]).is_file(), done)

    open_still = agent.failure("page_wait", tabId=tab, event="closed", timeoutMs=300)
    check("a tab that stays open times out", "still open" in open_still["content"][0]["text"], open_still)
    command_tab = agent.value("tab_open", url=url + "/?closing")["tabId"]
    agent.value("tab_show", tabId=command_tab)
    answer = {}
    waiting = threading.Thread(target=lambda: answer.update(agent.value("page_wait", tabId=command_tab, event="closed", timeoutMs=20000)))
    waiting.start()
    time.sleep(0.5)
    with commands.open("a") as file:
        file.write("cra://action/closeTab\n")
    waiting.join(timeout=30)
    check("a tab the user closes ends the wait", answer == {"status": "matched", "event": "closed"}, answer)

    # From a shell: one command clicks, the next waits. They share a session.
    def cra(*words):
        done = subprocess.run([str(executable), "--cli", *words], env=environment, capture_output=True, text=True, timeout=60)
        return done.returncode, done.stdout, done.stderr
    eventually(lambda: cra("tabs_list")[0] == 0)
    assert cra("page_click", "tabId=" + tab, "selector=#log")[0] == 0
    code, out, err = cra("page_wait", "tabId=" + tab, "event=console", "match=saved")
    check("the cra command waits for what the command before it caused", code == 0 and json.loads(out)["entry"]["text"] == "saved now", (code, out, err))
    code, out, err = cra("page_wait", "tabId=" + tab, "event=console", "match=never", "timeoutMs=300")
    check("the cra command exits 1 when nothing comes", code == 1 and "no matching console message" in err, (code, out, err))

    agent.close()
    print("ALL " + str(len(checks)) + " CHECKS PASSED", flush=True)
finally:
    with commands.open("a") as file:
        file.write("cra://debug?quit=1\n")
    try:
        process.wait(timeout=20)
    except subprocess.TimeoutExpired:
        process.kill()
    server.shutdown()
    print("ARTIFACT " + str(folder), flush=True)
