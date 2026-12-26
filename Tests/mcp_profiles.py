#!/usr/bin/env python3
"""Real-app checks for Settings ▸ AI ▸ Agents ▸ Profiles agents can access (Discussion #1183): with only some profiles
checked, an agent sees and reaches nothing of the others (tabs, spaces, windowless pages, history, site notes), what it
had there ends at once, and Claude in Chrome pauses. A temporary data folder with a Home space on the Default profile and
a Work space on a Work profile, one localhost server, Cra behind other apps (CRA_TEST_BACKGROUND).

    python3 Tests/mcp_profiles.py --app build/Cra.app
"""
import argparse
import ctypes
import http.server
import json
import os
from pathlib import Path
import plistlib
import socket
import subprocess
import sys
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
# Short: a Unix socket path holds at most 104 bytes.
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-prof-", dir="/tmp"))
data = folder / "data"
data.mkdir()

work = str(uuid.uuid4()).upper()
theme = {"colors": ["#8389FF", "#8389FF"], "intensity": 0.5, "noise": 0.0,
         "appearance": "light", "accent": "#8389FF", "solid": True, "key": ["#8389FF"]}
sidebar = {"version": 1, "spaceOrder": [], "spaces": [], "items": [], "profiles": [{"id": work, "name": "Work"}]}
for title, profile in (("Home", None), ("Work", work)):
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

def current_launcher():
    buf = ctypes.create_string_buffer(4096)
    libproc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
    path = buf.value.decode() if libproc.proc_pidpath(os.getpid(), buf, len(buf)) > 0 else os.path.realpath(sys.executable)
    cs = subprocess.run(["codesign", "-dv", path], capture_output=True, text=True).stderr
    team = next((l.split("=", 1)[1].strip() for l in cs.splitlines() if l.startswith("TeamIdentifier=") and "not set" not in l), None)
    return f"team:{team}" if team else f"path:{path}"

mcp_json = data / "mcp.json"
mcp_json.write_text(json.dumps({"agents": [{"id": f"profile-agent|{current_launcher()}", "name": "profile-agent", "via": "",
                                            "allowed": True, "decided": "2026-12-04T09:00:00Z"}]}))
commands = folder / "commands"
commands.touch()
socket_path = data / "mcp.sock"
fixtures = Path(__file__).parent / "Fixtures/MCP"
claude_host = data / "Chromium/NativeMessagingHosts/com.anthropic.claude_code_browser_extension.json"
checks = []

def check(name, condition, detail=None):
    assert condition, name + (": " + json.dumps(detail)[:800] if detail is not None else "")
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

class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        page = fixtures / "agent.html"
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(page.read_bytes())
    def log_message(self, *args):
        pass

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=server.serve_forever, daemon=True).start()
url = "http://127.0.0.1:" + str(server.server_port)

# A home of its own with Claude Code's native helper in it, so Cra links Claude in Chrome's host (KnownNativeHosts) and the
# pause can be seen. CFFIXED_USER_HOME moves NSHomeDirectory for the test copy only.
home = folder / "home"
helper = home / ".claude/chrome/chrome-native-host"
helper.parent.mkdir(parents=True)
helper.write_text("#!/bin/sh\nexit 0\n")
helper.chmod(0o755)
environment = dict(os.environ, CRA_DATA_DIR=str(data), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1",
                   CFFIXED_USER_HOME=str(home))
log = (folder / "browser.log").open("ab")
process = subprocess.Popen([str(executable), "-mcpEnabled", "YES", "-mcpAllowsScripts", "YES", "-mcpAllowsHistory", "YES"],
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
                                                    "clientInfo": {"name": "profile-agent", "version": "1"}})
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()
        self.lock = threading.Lock()
    def call(self, method, params=None):
        self.next_id += 1
        message = {"jsonrpc": "2.0", "id": self.next_id, "method": method}
        if params is not None:
            message["params"] = params
        self.proc.stdin.write(json.dumps(message).encode() + b"\n")
        self.proc.stdin.flush()
        return json.loads(self.proc.stdout.readline())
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

def saved():
    return json.loads(mcp_json.read_text())

try:
    eventually(listening, timeout=40)
    agent = Client()
    listed = lambda: {t["id"]: t for t in value(agent.tool("tabs_list"))}
    def ready(tab):
        return not failure(agent.tool("page_wait", tabId=tab, selector="body", state="visible", timeoutMs=1000))
    def js(tab, expression):
        return value(agent.tool("page_evaluate", tabId=tab, expression=expression))["result"].get("value")

    home = value(agent.tool("tab_open", url=url + "/agent.html?home-visit", space="Home"))["tabId"]
    office = value(agent.tool("tab_open", url=url + "/agent.html?work-visit", space="Work"))["tabId"]
    hidden = value(agent.tool("tab_open", url=url + "/agent.html?work-windowless", space="Work", windowless=True))["tabId"]
    for tab in (home, office, hidden):
        eventually(lambda: ready(tab), timeout=30)
    js(home, "document.cookie = 'who=home; path=/'")
    js(office, "document.cookie = 'who=work; path=/'")
    check("a windowless page opens in the named space's profile", "who=work" in js(hidden, "document.cookie"))
    check("All profiles is the default: every profile's tabs are listed", {home, office, hidden} <= set(listed()))
    check("an mcp.json from before the setting keeps All profiles", "profiles" not in saved())
    value(agent.tool("site_notes", action="set", tabId=office, text="shared notes"))
    check("under All profiles notes stay in the shared folder", any(p.suffix == ".md" for p in (data / "Notes").iterdir()))
    check("under All profiles Claude in Chrome's host is linked", eventually(claude_host.exists))

    command("cra://debug?mcpProfile=off&profile=all")
    eventually(lambda: "profiles" in saved())
    check("unchecking All profiles keeps every profile checked", {home, office, hidden} <= set(listed())
          and sorted(saved()["profiles"]) == sorted(["default", work]))

    pending = []
    waiting = threading.Thread(target=lambda: pending.append(Client().tool("page_wait", tabId=office, text="never on the page", timeoutMs=10000)))
    command("cra://debug?mcpProfile=off&profile=default")
    eventually(lambda: home not in listed())
    check("an unchecked profile's tabs leave tabs_list", office in listed() and hidden in listed())
    check("tabs_search finds nothing of it", value(agent.tool("tabs_search", query="home-visit"))["count"] == 0)
    check("its tab is refused by id, alone or in a batch",
          all(failure(agent.tool(name, tabId=home, **args)) for name, args in (
              ("page_read", {}), ("page_snapshot", {}), ("page_evaluate", {"expression": "document.cookie"}),
              ("page_click", {"selector": "body"}), ("page_batch", {"steps": [{"tool": "page_read", "arguments": {}}]}),
              ("tab_show", {}), ("tab_update", {"title": "Changed"}), ("tab_close", {}), ("site_notes", {"action": "get"}))))
    error = failure(agent.tool("tab_open", url=url + "/agent.html", space="Home"))
    check("its space is unknown and unlisted", error.endswith("Spaces: Work."), error)
    opened = value(agent.tool("tab_open", url=url + "/agent.html?fallback"))["tabId"]
    check("with no space named, a tab opens in a space agents may use", listed()[opened]["space"] == "Work")
    loose = value(agent.tool("tab_open", url=url + "/agent.html?loose", windowless=True))["tabId"]
    eventually(lambda: ready(loose), timeout=30)
    check("with no space named, a windowless page opens in an allowed profile", "who=work" in js(loose, "document.cookie"))
    check("tabs can't move into it or be gathered from it",
          all(failure(agent.tool(name, **args)) for name, args in (
              ("tab_move", {"tabId": office, "space": "Home"}),
              ("tab_move", {"tabId": office, "section": "pinned", "after": home}),
              ("folder_create", {"name": "Taken", "space": "Home"}),
              ("folder_create", {"name": "Taken", "tabIds": [office, home]}))))
    check("a refused move moves nothing", listed()[office]["section"] == "today" and listed()[office]["space"] == "Work")
    rows = eventually(lambda: value(agent.tool("history_search", query="visit"))["entries"], timeout=10)
    check("history comes only from checked profiles", any("work-visit" in r["url"] for r in rows)
          and not any("home-visit" in r["url"] for r in rows), rows)
    check("the shared notes are hidden while profiles are limited", value(agent.tool("site_notes", action="get", tabId=office))["notes"] == "")
    value(agent.tool("site_notes", action="set", tabId=office, text="work notes"))
    check("a limited profile's notes go in its own folder", (data / "Notes" / work).is_dir()
          and value(agent.tool("site_notes", action="get", tabId=office))["notes"] == "work notes"
          and value(agent.tool("page_snapshot", tabId=office))["notes"]["text"] == "work notes")
    # GitHub #1362: a clean windowless tab holds nothing of the user's, so it has no site notes. Read as Default's,
    # its notes reached Default's folder (Default unchecked here) or the shared notes.
    clean = value(agent.tool("tab_open", url=url + "/agent.html?clean", windowless=True, clean=True))["tabId"]
    eventually(lambda: ready(clean), timeout=30)
    refused = [failure(agent.tool("site_notes", tabId=clean, **args)) for args in (
        {"action": "get"}, {"action": "set", "text": "clean notes"}, {"action": "append", "text": "more"}, {"action": "delete"})]
    check("a clean tab's site notes are refused, Default closed", all(r and "clean" in r for r in refused), refused)
    check("and nothing is written for Default", not (data / "Notes" / "default").exists())
    check("a clean tab's snapshot carries no notes", "notes" not in value(agent.tool("page_snapshot", tabId=clean)))
    check("Claude in Chrome pauses while profiles are limited", eventually(lambda: not (claude_host.exists() or claude_host.is_symlink())))

    waiting.start()
    time.sleep(1)
    command("cra://debug?mcpProfile=off&profile=" + work)
    waiting.join(timeout=8)
    check("unchecking a profile stops a call in flight there", bool(pending) and failure(pending[0]), pending)
    eventually(lambda: office not in listed())
    check("its windowless pages close", hidden not in listed() and loose not in listed()
          and failure(agent.tool("page_read", tabId=hidden)))
    check("with no profile checked an agent can open nothing",
          "can't use any profile" in failure(agent.tool("tab_open", url=url + "/agent.html"))
          and value(agent.tool("history_search", query="visit"))["count"] == 0)

    command("cra://debug?mcpProfile=on&profile=" + work)
    eventually(lambda: office in listed())
    check("checking a profile again gives its tabs back, and only its", home not in listed())
    command("cra://debug?mcpProfile=on&profile=all")
    eventually(lambda: home in listed())
    check("All profiles gives every profile back", "profiles" not in saved() and saved()["rememberedProfiles"] == [work])
    # A locked space (Discussion #929): closed to agents whatever its profile, until the person unlocks it.
    command("cra://debug?focusSpace=Work")
    command("cra://debug?spaceLockAnswer=yes")
    command("cra://debug?spaceLockDo=lock")
    time.sleep(1)
    command("cra://debug?answerDialog=Lock%20Space")
    eventually(lambda: office not in listed())
    check("a locked space's tabs leave tabs_list, another space's stay", home in listed())
    check("tabs_search finds nothing of it either", value(agent.tool("tabs_search", query="work-visit"))["count"] == 0)
    check("its tab is refused by id", all(failure(agent.tool(name, tabId=office, **args)) for name, args in (
        ("page_read", {}), ("page_screenshot", {}), ("tab_show", {}), ("tab_close", {}), ("tab_move", {"space": "Home"}))))
    errors = [failure(agent.tool("tab_open", url=url + "/agent.html", space="Work")), failure(agent.tool("tab_open", url=url + "/agent.html")),
              failure(agent.tool("folder_create", name="Taken", space="Work")), failure(agent.tool("tab_move", tabId=home, space="Work"))]
    check("nothing opens or moves there, named or in front", all(e and "is locked" in e for e in errors), errors)
    command("cra://debug?spaceLockDo=press")
    eventually(lambda: office in listed())
    check("unlocked, its tabs are back", listed()[office]["space"] == "Work" and listed()[home]["space"] == "Home")
    command("cra://debug?focusSpace=Home")

    spotless = value(agent.tool("tab_open", url=url + "/agent.html?clean-all", windowless=True, clean=True))["tabId"]
    eventually(lambda: ready(spotless), timeout=30)
    error = failure(agent.tool("site_notes", action="get", tabId=spotless))
    check("under All profiles a clean tab doesn't read the shared notes", error and "clean" in error, error)
    check("nor does its snapshot", "notes" not in value(agent.tool("page_snapshot", tabId=spotless)))
    check("under All profiles a profile's own notes still win, others read the shared ones",
          value(agent.tool("site_notes", action="get", tabId=office))["notes"] == "work notes"
          and value(agent.tool("site_notes", action="get", tabId=home))["notes"] == "shared notes")
    check("All profiles brings Claude in Chrome back", eventually(claude_host.exists))
    command("cra://debug?mcpProfile=off&profile=all")
    # The tabs go before mcp.json is written.
    eventually(lambda: home not in listed() and "profiles" in saved())
    check("unchecking All profiles brings the last selection back", office in listed() and saved()["profiles"] == [work])
    agent.close()
    command("cra://debug?quit=1")
    check("Cra quits cleanly", process.wait(timeout=20) == 0)
    check("the selection is kept in mcp.json", saved().get("profiles") == [work])
    print("ALL " + str(len(checks)) + " CHECKS PASSED", flush=True)
finally:
    if process.poll() is None:
        command("cra://debug?quit=1")
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
    server.shutdown()
    print("ARTIFACT " + str(folder), flush=True)
