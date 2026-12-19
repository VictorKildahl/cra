#!/usr/bin/env python3
"""Real-app MCP checks for same-document background handoff (PR 0–PR 3):
same-document round-trip without reload, zero Today pollution, non-focus-stealing,
log/mock clearing, explicit return vs terminal cancel, Cmd+O promote, Cmd+. take over,
profile revoke, disconnect cleanup, short-lived CLI refusal, and hidden launch."""
import argparse
import base64
import http.server
import json
import os
from pathlib import Path
import plistlib
import select
import socket
import struct
import subprocess
import tempfile
import threading
import time

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/engine/Cra.app")
options = parser.parse_args()
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    info = plistlib.load(file)
executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
bundle_id = info["CFBundleIdentifier"]
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-handoff-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
commands = folder / "commands"
commands.touch()
socket_path = profile / "mcp.sock"
log = (folder / "browser.log").open("ab")
process = None
clients = []
ours = set()
get_counts = {}
lock = threading.Lock()


def check(name, condition, detail=None):
    assert condition, name if detail is None else f"{name}: {detail}"
    print("PASS " + name, flush=True)


def eventually(predicate, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            return result
        time.sleep(0.1)
    raise AssertionError("Condition timed out")


class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?", 1)[0]
        with lock:
            get_counts[path] = get_counts.get(path, 0) + 1
        if path == "/api":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"ok":true}')
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        body = (
            f"<!doctype html><title>Page {path}</title>"
            f"<h1>{path}</h1>"
            "<input id='draft' type='text' value=''>"
            "<button id='btn' onclick=\"window.__clicks=(window.__clicks||0)+1;document.getElementById('out').textContent='clicked:'+window.__clicks\">Click</button>"
            "<div id='out'>idle</div>"
        )
        try:
            self.wfile.write(body.encode())
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=server.serve_forever, daemon=True).start()
base_url = "http://127.0.0.1:" + str(server.server_port)


def command(value):
    with commands.open("a") as file:
        file.write(value + "\n")


def log_text():
    path = profile / "cra.log"
    return path.read_text(errors="replace") if path.exists() else ""


def command_and_wait(url_str, marker_prefix, timeout=15):
    before_len = len(log_text())
    command(url_str)
    def found():
        chunk = log_text()[before_len:]
        for line in reversed(chunk.splitlines()):
            if marker_prefix in line:
                return line
        return None
    return eventually(found, timeout=timeout)


def listening():
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.connect(str(socket_path))
        return True
    except OSError:
        return False


def launch():
    global process
    environment = dict(os.environ, CRA_DATA_DIR=str(profile), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1")
    process = subprocess.Popen(
        [str(executable), "-mcpEnabled", "YES", "-mcpApprovesAgents", "YES", "-mcpAllowsScripts", "YES"],
        env=environment,
        stdout=log,
        stderr=log,
    )
    ours.add(str(process.pid))
    marker = ("pid " + str(process.pid) + " reads commands from CRA_COMMAND_FILE").encode()
    eventually(lambda: marker in (folder / "browser.log").read_bytes(), 30)
    eventually(listening, 30)


def quit_browser():
    global process
    if process is not None and process.poll() is None:
        command("cra://debug?quit=1")
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            raise AssertionError("Browser did not quit cleanly")
    process = None


def defaults(*arguments):
    return subprocess.run(["defaults", *arguments], capture_output=True, text=True)


def cra_pids():
    found = subprocess.run(["pgrep", "-f", str(executable)], capture_output=True, text=True).stdout.split()
    mine = {str(c.proc.pid) for c in clients}
    return [
        pid
        for pid in found
        if pid not in mine
        and "--mcp" not in subprocess.run(["ps", "-o", "args=", "-p", pid], capture_output=True, text=True).stdout
    ]


def running_copies():
    return subprocess.run(["lsappinfo", "find", "bundleid=" + bundle_id], capture_output=True, text=True).stdout.split()


class Client:
    def __init__(self, timeout=125, cra_session=None, env_extra=None):
        env = dict(os.environ, CRA_DATA_DIR=str(profile))
        if env_extra:
            env.update(env_extra)
        self.proc = subprocess.Popen(
            [str(executable), "--mcp", str(socket_path)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
        )
        self.next_id = 0
        self.timeout = timeout
        clients.append(self)
        params = {
            "protocolVersion": "2025-11-25",
            "capabilities": {},
            "clientInfo": {"name": "cra-handoff-test", "version": "1"},
        }
        if cra_session is not None:
            params["_meta"] = {"craSession": cra_session}
        result = self.call("initialize", params)
        assert "result" in result, result
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()

    def send_request(self, method, params=None):
        self.next_id += 1
        req_id = self.next_id
        request = {"jsonrpc": "2.0", "id": req_id, "method": method}
        if params is not None:
            request["params"] = params
        self.proc.stdin.write(json.dumps(request).encode() + b"\n")
        self.proc.stdin.flush()
        return req_id

    def send_notification(self, method, params=None):
        note = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            note["params"] = params
        self.proc.stdin.write(json.dumps(note).encode() + b"\n")
        self.proc.stdin.flush()

    def read_response(self, timeout=None):
        wait = self.timeout if timeout is None else timeout
        assert select.select([self.proc.stdout], [], [], wait)[0], "MCP response timeout"
        line = self.proc.stdout.readline()
        if not line:
            raise EOFError("MCP connection closed: " + self.proc.stderr.read().decode(errors="replace"))
        return json.loads(line)

    def call(self, method, params=None):
        req_id = self.send_request(method, params)
        response = self.read_response()
        assert response["id"] == req_id
        return response

    def tool(self, name, arguments=None):
        return self.call("tools/call", {"name": name, "arguments": arguments or {}})

    def close(self):
        if self.proc.poll() is None:
            try:
                self.proc.stdin.close()
            except Exception:
                pass
            self.proc.wait(timeout=5)


def value(response):
    assert not response.get("error"), response
    result = response["result"]
    assert not result.get("isError"), result
    return json.loads(result["content"][0]["text"])


def failure(response):
    result = response.get("result", {})
    return response.get("error", {}).get("message") or (result["content"][0]["text"] if result.get("isError") else None)


def tabs(client):
    return value(client.tool("tabs_list"))


def js(client, tab, expression):
    return value(client.tool("page_evaluate", {"tabId": tab, "expression": expression}))["result"].get("value")


def ready(client, tab):
    eventually(lambda: next((t for t in tabs(client) if t["id"] == tab and t["loaded"]), None))
    value(client.tool("page_wait", {"tabId": tab}))


def count_of(path):
    with lock:
        return get_counts.get(path, 0)


if cra_pids() or running_copies():
    server.shutdown()
    raise SystemExit("quit every copy of " + bundle_id + " first: this test won't stop a copy it didn't start")

saved_enabled = None
try:
    launch()
    c1 = Client()
    c2 = Client()

    # Ensure tools/list advertises tab_handoff (38 when history_search is off by default) and leaves existing contracts intact.
    tools_resp = c1.call("tools/list")["result"]["tools"]
    tool_names = [t["name"] for t in tools_resp]
    check("tools/list includes tab_handoff (38 with history_search off)", len(tools_resp) == 38 and "tab_handoff" in tool_names and "history_search" not in tool_names, (len(tools_resp), "tab_handoff" in tool_names))

    # Remember baseline sidebar tabs (non-windowless).
    baseline_sidebar = [t["id"] for t in tabs(c1) if not t.get("windowless")]
    baseline_selected = [t["id"] for t in tabs(c1) if t.get("selected")]

    # --- TEST 1: PR 0 Same-document round-trip, zero reload, zero Today pollution, log/mock clearing ---
    opened = value(c1.tool("tab_open", {"url": base_url + "/form", "windowless": True, "handoffCapable": True}))
    t1 = opened["tabId"]
    check("tab_open reports handoffCapable", opened.get("handoffCapable") is True and opened.get("windowless") is True, opened)
    ready(c1, t1)

    after_sidebar = [t["id"] for t in tabs(c1) if not t.get("windowless")]
    after_selected = [t["id"] for t in tabs(c1) if t.get("selected")]
    check("handoffCapable background tab does not pollute Today sidebar", after_sidebar == baseline_sidebar)
    check("selected tab in main window did not change", after_selected == baseline_selected)

    shot1 = c1.tool("page_screenshot", {"tabId": t1, "format": "png"})["result"]
    check("initial background screenshot succeeds", not shot1.get("isError") and shot1["content"][0]["type"] == "image")
    shot1_png = base64.b64decode(shot1["content"][0]["data"])
    check("initial PNG is valid", shot1_png[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", shot1_png[16:24]) == (1280, 800))

    webdriver = js(c1, t1, "navigator.webdriver")
    ua = js(c1, t1, "navigator.userAgent")
    check("no headless/webdriver markers", webdriver is False and "HeadlessChrome" not in ua, (webdriver, ua))

    # Populate live JS marker, sessionStorage, unsubmitted input, console log, network log, and mock.
    js(c1, t1, "window.__handoffMarker='same-doc-ok'; sessionStorage.setItem('tok','s1'); console.log('pre-secret-log');")
    fill_res = value(c1.tool("page_fill", {"tabId": t1, "selector": "#draft", "text": "half-typed-secret"}))
    before_draft = js(c1, t1, "document.getElementById('draft').value")
    check("pre-handoff form filled", before_draft == "half-typed-secret", (fill_res, before_draft))
    value(c1.tool("page_network", {"tabId": t1}))
    js(c1, t1, "fetch('/api').then(r => r.text())")
    eventually(lambda: len(value(c1.tool("page_network", {"tabId": t1}))["requests"]) >= 1)
    check("pre-handoff console log captured", len(value(c1.tool("page_console", {"tabId": t1}))["entries"]) >= 1)
    value(c1.tool("page_mock", {"tabId": t1, "action": "set", "url": "/api", "body": '{"mocked":true}'}))
    check("pre-handoff mock installed", len(value(c1.tool("page_mock", {"tabId": t1, "action": "list"}))["rules"]) == 1)

    form_gets_before = count_of("/form")
    check("recorded initial /form GET count", form_gets_before >= 1, form_gets_before)

    act_before = command_and_wait("cra://debug?activations=before", "activations before:")
    started = value(c1.tool("tab_handoff", {"tabId": t1, "action": "start", "reason": "Sign in"}))
    hid = started["handoffId"]
    check("tab_handoff start returns waiting_user without stealing front",
          started["state"] == "waiting_user" and started["shownToUser"] is False and started["needsUserOpen"] is True, started)
    act_after = command_and_wait("cra://debug?activations=after", "activations after:")
    check("start triggered zero background activations", "background=0" in act_after and not ("active=0" in act_before and "active=1" in act_after), (act_before, act_after))

    # All page tools must be blocked during waiting_user for original owner and other clients.
    for blocked_tool, args in [
        ("page_read", {"tabId": t1}),
        ("page_snapshot", {"tabId": t1}),
        ("page_screenshot", {"tabId": t1}),
        ("page_click", {"tabId": t1, "selector": "#btn"}),
        ("page_evaluate", {"tabId": t1, "expression": "1+1"}),
        ("page_network", {"tabId": t1}),
        ("page_console", {"tabId": t1}),
        ("page_navigate", {"tabId": t1, "url": base_url + "/other"}),
        ("tab_close", {"tabId": t1}),
    ]:
        check(f"{blocked_tool} blocked during waiting_user", failure(c1.tool(blocked_tool, args)) is not None)
    check("another client cannot resume or inspect handoff", failure(c2.tool("tab_handoff", {"tabId": t1, "action": "status"})) is not None)
    check("resume blocked before user returns", failure(c1.tool("tab_handoff", {"tabId": t1, "action": "resume", "handoffId": hid})) is not None)

    # Read-only status is retryable.
    check("status retry 1 == waiting_user", value(c1.tool("tab_handoff", {"tabId": t1, "action": "status"}))["state"] == "waiting_user")
    check("status retry 2 == waiting_user", value(c1.tool("tab_handoff", {"tabId": t1, "action": "status"}))["state"] == "waiting_user")

    # Open Little Window on user action -> still zero reload!
    open_log = command_and_wait(f"cra://debug?handoffAction=open&tab={t1}", "handoff open:")
    check("handoff Little Window opened", "handoff open: ok" in open_log, open_log)
    time.sleep(0.3)
    check("zero reload on adopting into Little Window", count_of("/form") == form_gets_before, (count_of("/form"), form_gets_before))

    # Explicit user Return to Agent.
    ret_log = command_and_wait(f"cra://debug?handoffAction=return&tab={t1}", "handoff return:")
    check("explicit Return to Agent triggered", "handoff return: ok" in ret_log, ret_log)

    # Status is read-only & retryable in returned_by_user, and page tools remain gated until resume!
    check("status retry 1 == returned_by_user", value(c1.tool("tab_handoff", {"tabId": t1, "action": "status"}))["state"] == "returned_by_user")
    check("status retry 2 == returned_by_user", value(c1.tool("tab_handoff", {"tabId": t1, "action": "status"}))["state"] == "returned_by_user")
    check("page_evaluate still gated before explicit resume", failure(c1.tool("page_evaluate", {"tabId": t1, "expression": "1"})) is not None)
    check("other owner cannot resume", failure(c2.tool("tab_handoff", {"tabId": t1, "action": "resume", "handoffId": hid})) is not None)
    stale_id = "00000000-0000-0000-0000-000000000000"
    check("stale handoffId cannot resume", failure(c1.tool("tab_handoff", {"tabId": t1, "action": "resume", "handoffId": stale_id})) is not None)

    resumed = value(c1.tool("tab_handoff", {"tabId": t1, "action": "resume", "handoffId": hid}))
    check("original owner resume succeeds once", resumed["state"] == "background" and resumed["handoffId"] == hid, resumed)
    check("duplicate resume rejected", failure(c1.tool("tab_handoff", {"tabId": t1, "action": "resume", "handoffId": hid})) is not None)

    # Verify same-document round-trip invariants!
    check("JS marker preserved after round-trip", js(c1, t1, "window.__handoffMarker") == "same-doc-ok")
    check("sessionStorage preserved after round-trip", js(c1, t1, "sessionStorage.getItem('tok')") == "s1")
    after_draft = js(c1, t1, "document.getElementById('draft').value")
    check("unsubmitted form value preserved after round-trip", after_draft == "half-typed-secret", after_draft)
    check("zero second HTTP request after round-trip", count_of("/form") == form_gets_before, (count_of("/form"), form_gets_before))

    shot2 = c1.tool("page_screenshot", {"tabId": t1, "format": "png"})["result"]
    shot2_png = base64.b64decode(shot2["content"][0]["data"])
    check("post-return screenshot works", not shot2.get("isError") and shot2["content"][0]["type"] == "image" and shot2_png[:8] == b"\x89PNG\r\n\x1a\n")
    value(c1.tool("page_click", {"tabId": t1, "selector": "#btn"}))
    check("post-return page_click works", js(c1, t1, "document.getElementById('out').textContent") == "clicked:1")

    # Verify pre-handoff console/network history and mocks were cleared!
    net_after = value(c1.tool("page_network", {"tabId": t1}))["requests"]
    con_after = value(c1.tool("page_console", {"tabId": t1}))["entries"]
    mocks_after = value(c1.tool("page_mock", {"tabId": t1, "action": "list"}))["rules"]
    check("historical network logs cleared across handoff", len(net_after) == 0, net_after)
    check("historical console logs cleared across handoff", all("pre-secret-log" not in e.get("text", "") for e in con_after), con_after)
    check("mocks cleared across handoff", len(mocks_after) == 0, mocks_after)
    check("Today sidebar still clean after round-trip", [t["id"] for t in tabs(c1) if not t.get("windowless")] == baseline_sidebar)
    value(c1.tool("tab_close", {"tabId": t1}))

    # --- TEST 2: Cancel semantics (user close & agent cancel are terminal) ---
    t2 = value(c1.tool("tab_open", {"url": base_url + "/cancel-page", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(c1, t2)
    value(c1.tool("tab_handoff", {"tabId": t2, "action": "start"}))
    command_and_wait(f"cra://debug?handoffAction=open&tab={t2}", "handoff open:")
    cancel_log = command_and_wait(f"cra://debug?handoffAction=cancel&tab={t2}", "handoff cancel:")
    check("user cancel close triggered", "handoff cancel: ok" in cancel_log, cancel_log)
    eventually(lambda: value(c1.tool("tab_handoff", {"tabId": t2, "action": "status"}))["state"] == "cancelled")
    check("resume fails after user cancel", failure(c1.tool("tab_handoff", {"tabId": t2, "action": "resume"})) is not None)
    check("page_read fails after user cancel", failure(c1.tool("page_read", {"tabId": t2})) is not None)
    archive_file = profile / "archive.json"
    archive_text = archive_file.read_text(errors="replace") if archive_file.exists() else ""
    check("cancelled handoff page not archived to Library", "/cancel-page" not in archive_text)

    t3 = value(c1.tool("tab_open", {"url": base_url + "/agent-cancel", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(c1, t3)
    value(c1.tool("tab_handoff", {"tabId": t3, "action": "start"}))
    check("agent cancel returns cancelled", value(c1.tool("tab_handoff", {"tabId": t3, "action": "cancel"}))["state"] == "cancelled")
    check("resume fails after agent cancel", failure(c1.tool("tab_handoff", {"tabId": t3, "action": "resume"})) is not None)

    # --- TEST 3: Cmd+O Promote to Main Window ---
    t4 = value(c1.tool("tab_open", {"url": base_url + "/promote", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(c1, t4)
    js(c1, t4, "window.__handoffMarker='promoted-live'")
    value(c1.tool("page_fill", {"tabId": t4, "selector": "#draft", "text": "keep-me"}))
    promote_gets_before = count_of("/promote")
    value(c1.tool("tab_handoff", {"tabId": t4, "action": "start"}))
    command_and_wait(f"cra://debug?handoffAction=open&tab={t4}", "handoff open:")
    prom_log = command_and_wait(f"cra://debug?handoffAction=promote&tab={t4}", "handoff promote:")
    check("Cmd+O promote triggered", "handoff promote: ok" in prom_log, prom_log)
    check("status reports promoted_to_user", value(c1.tool("tab_handoff", {"tabId": t4, "action": "status"}))["state"] == "promoted_to_user")
    check("resume rejected after promote", failure(c1.tool("tab_handoff", {"tabId": t4, "action": "resume"})) is not None)
    promoted_row = eventually(lambda: next((t for t in tabs(c2) if not t.get("windowless") and "/promote" in t.get("url", "")), None))
    check("promoted tab appears in Today with zero reload",
          promoted_row["section"] == "today" and count_of("/promote") == promote_gets_before, (promoted_row, count_of("/promote")))
    check("promoted tab keeps JS marker", js(c2, promoted_row["id"], "window.__handoffMarker") == "promoted-live")
    check("promoted tab keeps form value", js(c2, promoted_row["id"], "document.getElementById('draft').value") == "keep-me")
    # The promoted page is the user's now, not an agent's: the engine stops muting it (and refusing its permission
    # prompts, cancelling its downloads, dropping its app links), as for any tab (-[CraBrowser handToUser]).
    mute_log = command_and_wait("cra://debug?tabMute=promoted", "tab mute promoted:")
    promoted_mute = next((row for row in mute_log.split("tab mute promoted: ", 1)[-1].split(", ") if "/promote" in row), "")
    check("promoted tab is no longer muted as an agent page", "page=unmuted" in promoted_mute, mute_log)
    c1.close()
    time.sleep(0.3)
    check("promoted Today tab survives original client disconnect",
          any(t["id"] == promoted_row["id"] for t in tabs(c2)))
    value(c2.tool("tab_close", {"tabId": promoted_row["id"]}))

    # --- TEST 4: Cmd+. Take Over, Profile Revoke, and Disconnect Cleanup ---
    c3 = Client()
    t5 = value(c3.tool("tab_open", {"url": base_url + "/takeover", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(c3, t5)
    value(c3.tool("tab_handoff", {"tabId": t5, "action": "start"}))
    command_and_wait(f"cra://debug?handoffAction=open&tab={t5}", "handoff open:")
    to_log = command_and_wait(f"cra://debug?handoffAction=takeover&tab={t5}", "handoff takeover:")
    check("Cmd+. Take Over triggered", "handoff takeover: ok" in to_log, to_log)
    eventually(lambda: c3.proc.poll() is not None, 15)
    st1 = command_and_wait("cra://debug?handoffAction=state", "handoff state:")
    check("Take Over cleaned all handoff windows", "waiting=0 windows=0" in st1, st1)

    c4 = Client()
    t6 = value(c4.tool("tab_open", {"url": base_url + "/revoke", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(c4, t6)
    value(c4.tool("tab_handoff", {"tabId": t6, "action": "start"}))
    command("cra://debug?mcpProfile=off&profile=all")
    command("cra://debug?mcpProfile=off&profile=default")
    eventually(lambda: "waiting=0 windows=0" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 15)
    check("Profile revoke reports revoked status", value(c4.tool("tab_handoff", {"tabId": t6, "action": "status"}))["state"] == "revoked")
    command("cra://debug?mcpProfile=on&profile=all")
    eventually(lambda: "profiles=all" in command_and_wait("cra://debug?mcpSettings=restored", "mcp settings restored:"), 10)

    t7 = value(c4.tool("tab_open", {"url": base_url + "/eof", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(c4, t7)
    value(c4.tool("tab_handoff", {"tabId": t7, "action": "start"}))
    c4.close()
    eventually(lambda: "waiting=0 windows=0" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 15)
    check("Disconnect EOF destroys unpromoted handoff tab", True)

    # --- TEST 4b: tab_handoff(action="wait"), duplicate reject, cancel notification, EOF, bidi sanitization ---
    cw = Client()
    tw1 = value(cw.tool("tab_open", {"url": base_url + "/wait-timeout", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(cw, tw1)
    check("pure bidi reason rejected", failure(cw.tool("tab_handoff", {"tabId": tw1, "action": "start", "reason": "\u202e\u200f\u061c"})) is not None)
    sw1 = value(cw.tool("tab_handoff", {"tabId": tw1, "action": "start", "reason": "\u202eSign in\u200f"}))
    hid_w1 = sw1["handoffId"]
    banner_log = command_and_wait(f"cra://debug?handoffAction=banner&tab={tw1}", "handoff banner:")
    check("banner sanitizes bidi and shows real origin",
          base_url in banner_log and "\u202e" not in banner_log and "\u200f" not in banner_log and "Return (Not Waiting)" in banner_log,
          banner_log)

    # Timeout returns timedOut=true without disconnecting.
    timed = value(cw.tool("tab_handoff", {"tabId": tw1, "action": "wait", "handoffId": hid_w1, "timeoutMs": 1000}))
    check("wait timeout returns waiting_user with timedOut=true",
          timed["state"] == "waiting_user" and timed["timedOut"] is True and timed["handoffId"] == hid_w1, timed)
    check("connection stays alive after wait timeout",
          value(cw.tool("tab_handoff", {"tabId": tw1, "action": "status"}))["state"] == "waiting_user")

    # Concurrent duplicate wait is rejected.
    wait_req_id = cw.send_request("tools/call", {"name": "tab_handoff", "arguments": {"tabId": tw1, "action": "wait", "handoffId": hid_w1, "timeoutMs": 10000}})
    eventually(lambda: "waiters=1" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 5)
    banner_waiting = command_and_wait(f"cra://debug?handoffAction=banner&tab={tw1}", "handoff banner:")
    check("banner switches to Return to Agent while wait is active", "Return to Agent" in banner_waiting, banner_waiting)
    dup_req_id = cw.send_request("tools/call", {"name": "tab_handoff", "arguments": {"tabId": tw1, "action": "wait", "handoffId": hid_w1, "timeoutMs": 5000}})
    dup_resp = cw.read_response(timeout=5)
    check("duplicate wait rejected", dup_resp["id"] == dup_req_id and failure(dup_resp) is not None, dup_resp)

    # notifications/cancelled stops active wait and keeps connection healthy.
    cw.send_notification("notifications/cancelled", {"requestId": wait_req_id})
    cancel_resp = cw.read_response(timeout=5)
    check("notifications/cancelled aborts wait", cancel_resp["id"] == wait_req_id and failure(cancel_resp) is not None, cancel_resp)
    eventually(lambda: "waiters=0" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 5)

    # Wait woken by explicit Return.
    wait_ret_id = cw.send_request("tools/call", {"name": "tab_handoff", "arguments": {"tabId": tw1, "action": "wait", "handoffId": hid_w1, "timeoutMs": 10000}})
    eventually(lambda: "waiters=1" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 5)
    command_and_wait(f"cra://debug?handoffAction=open&tab={tw1}", "handoff open:")
    command_and_wait(f"cra://debug?handoffAction=return&tab={tw1}", "handoff return:")
    ret_resp = cw.read_response(timeout=5)
    ret_val = value(ret_resp)
    check("wait woken by Return", ret_resp["id"] == wait_ret_id and ret_val["state"] == "returned_by_user" and ret_val["timedOut"] is False, ret_val)
    # Immediate wait after Return does not block.
    imm_val = value(cw.tool("tab_handoff", {"tabId": tw1, "action": "wait", "handoffId": hid_w1, "timeoutMs": 5000}))
    check("immediate wait after Return returns immediately", imm_val["state"] == "returned_by_user" and imm_val["timedOut"] is False, imm_val)
    value(cw.tool("tab_handoff", {"tabId": tw1, "action": "cancel"}))

    # Wait woken by user Cancel.
    tw2 = value(cw.tool("tab_open", {"url": base_url + "/wait-cancel", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(cw, tw2)
    hid_w2 = value(cw.tool("tab_handoff", {"tabId": tw2, "action": "start"}))["handoffId"]
    wait_can_id = cw.send_request("tools/call", {"name": "tab_handoff", "arguments": {"tabId": tw2, "action": "wait", "handoffId": hid_w2, "timeoutMs": 10000}})
    eventually(lambda: "waiters=1" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 5)
    command_and_wait(f"cra://debug?handoffAction=open&tab={tw2}", "handoff open:")
    command_and_wait(f"cra://debug?handoffAction=cancel&tab={tw2}", "handoff cancel:")
    can_resp = cw.read_response(timeout=5)
    can_val = value(can_resp)
    check("wait woken by user Cancel", can_resp["id"] == wait_can_id and can_val["state"] == "cancelled" and can_val["timedOut"] is False, can_val)

    # Wait woken by Promote.
    tw3 = value(cw.tool("tab_open", {"url": base_url + "/wait-promote", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(cw, tw3)
    hid_w3 = value(cw.tool("tab_handoff", {"tabId": tw3, "action": "start"}))["handoffId"]
    wait_pro_id = cw.send_request("tools/call", {"name": "tab_handoff", "arguments": {"tabId": tw3, "action": "wait", "handoffId": hid_w3, "timeoutMs": 10000}})
    eventually(lambda: "waiters=1" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 5)
    command_and_wait(f"cra://debug?handoffAction=open&tab={tw3}", "handoff open:")
    command_and_wait(f"cra://debug?handoffAction=promote&tab={tw3}", "handoff promote:")
    pro_resp = cw.read_response(timeout=5)
    pro_val = value(pro_resp)
    check("wait woken by Promote", pro_resp["id"] == wait_pro_id and pro_val["state"] == "promoted_to_user" and pro_val["timedOut"] is False, pro_val)
    promoted_w = eventually(lambda: next((t for t in tabs(c2) if not t.get("windowless") and "/wait-promote" in t.get("url", "")), None))
    value(c2.tool("tab_close", {"tabId": promoted_w["id"]}))

    # Disconnect EOF during active wait immediately releases waiter and destroys handoff tab.
    tw4 = value(cw.tool("tab_open", {"url": base_url + "/wait-eof", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(cw, tw4)
    hid_w4 = value(cw.tool("tab_handoff", {"tabId": tw4, "action": "start"}))["handoffId"]
    cw.send_request("tools/call", {"name": "tab_handoff", "arguments": {"tabId": tw4, "action": "wait", "handoffId": hid_w4, "timeoutMs": 60000}})
    eventually(lambda: "waiters=1" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 5)
    cw.close()
    eventually(lambda: "waiting=0 windows=0 waiters=0" in command_and_wait("cra://debug?handoffAction=state", "handoff state:"), 10)
    check("disconnect EOF cancels active wait immediately", True)

    # --- TEST 5: Short-lived CLI refusal + CRA_LAUNCHED_BY_AGENT=1 hidden launch ---
    cli = Client(cra_session="cli-short")
    t_cli = value(cli.tool("tab_open", {"url": base_url + "/cli", "windowless": True, "handoffCapable": True}))["tabId"]
    ready(cli, t_cli)
    cli_err = failure(cli.tool("tab_handoff", {"tabId": t_cli, "action": "start"}))
    check("short-lived _meta.craSession CLI refused for handoff", cli_err is not None and "persistent MCP connection" in cli_err, cli_err)
    cli.close()
    c2.close()

    quit_browser()
    eventually(lambda: not cra_pids(), 30)

    saved_res = defaults("read", bundle_id, "mcpEnabled")
    saved_enabled = saved_res.stdout.strip() if saved_res.returncode == 0 else ""
    defaults("write", bundle_id, "mcpEnabled", "-bool", "YES")
    (profile / "mcp.json").write_text(json.dumps({"approvesAgents": True, "allowsScripts": True}))

    hidden_client = Client(timeout=60)
    t_hidden = value(hidden_client.tool("tab_open", {"url": base_url + "/hidden", "windowless": True, "handoffCapable": True}))["tabId"]
    ours.update(cra_pids())
    ready(hidden_client, t_hidden)
    front_hidden = subprocess.run(
        ["osascript", "-e", 'tell application "System Events" to get name of first process whose frontmost is true'],
        capture_output=True,
        text=True,
    ).stdout.strip()
    check("CRA_LAUNCHED_BY_AGENT=1 bridge launch stayed hidden", front_hidden != info["CFBundleExecutable"], front_hidden)
    check("hidden launch handoffCapable page executes JS", js(hidden_client, t_hidden, "1 + 41") == 42)
    hidden_client.close()
    eventually(lambda: not cra_pids(), 45)
    check("hidden launch quits cleanly after disconnect", "no agent is connected, quitting" in log_text(), log_text()[-1500:])
    print("PASS all mcp_handoff checks", flush=True)
finally:
    for c in clients:
        try:
            c.close()
        except Exception:
            pass
    try:
        quit_browser()
    except Exception as error:
        print("cleanup:", error)
    for pid in ours:
        args = subprocess.run(["ps", "-o", "args=", "-p", pid], capture_output=True, text=True).stdout
        if str(executable) in args and "--mcp" not in args:
            subprocess.run(["kill", pid])
    if saved_enabled is not None:
        if saved_enabled == "":
            defaults("delete", bundle_id, "mcpEnabled")
        else:
            defaults("write", bundle_id, "mcpEnabled", "-bool", "YES" if saved_enabled == "1" else "NO")
    server.shutdown()
