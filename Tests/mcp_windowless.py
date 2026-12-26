#!/usr/bin/env python3
"""Real-app MCP checks for windowless pages at a chosen size (tab_open width/height, page_viewport), in an empty
profile (clean=true), and for a Cra the bridge opens itself when none is running and that quits when agents are done.
Temporary data folder and localhost pages, behind other apps. Needs no Cra (of this build's bundle) running: it refuses
to start otherwise, and it only ever stops a Cra it started."""
import argparse
import base64
import http.server
import json
import os
from pathlib import Path
import plistlib
import re
import select
import socket
import struct
import subprocess
import tempfile
import threading
import time
from urllib.parse import quote

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/CraDev.app")
options = parser.parse_args()
# open and osascript get this path, not the bundle ID: macOS finds no copy in a temporary folder by its ID.
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    info = plistlib.load(file)
executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
bundle_id = info["CFBundleIdentifier"]
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-windowless-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
commands = folder / "commands"
commands.touch()
socket_path = profile / "mcp.sock"
log = (folder / "browser.log").open("ab")
process = None
clients = []
cookies_seen = {}

def check(name, condition, detail=None):
    assert condition, name if detail is None else f"{name}: {detail}"
    print("PASS " + name, flush=True)

def eventually(predicate, timeout=15):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = predicate()
        if result:
            return result
        time.sleep(.1)
    raise AssertionError("Condition timed out")

PAGE = """<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><title>%s</title>
<style>body{margin:0}#wide{display:block}@media (max-width:400px){#wide{display:none}}
#scheme{color:rgb(10,20,30)}@media (prefers-color-scheme: dark){#scheme{color:rgb(240,241,242)}}@media (prefers-color-scheme: light){#scheme{color:rgb(11,22,33)}}</style>
<script>window.loadSize=[innerWidth,innerHeight];window.loadDark=matchMedia('(prefers-color-scheme: dark)').matches;</script><p id="wide">wide layout</p><p id="scheme">%s</p>"""

class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        cookies_seen.setdefault(self.path, []).append(self.headers.get("Cookie", ""))
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        if self.path == "/signed-in":
            self.send_header("Set-Cookie", "who=user; Path=/; HttpOnly; SameSite=Lax")
        self.end_headers()
        if self.path == "/external-links":
            body = (
                "<!doctype html><title>External</title>"
                "<a id='ask-app' href='macappstore://apps.apple.com/app/id1?token=xyz'>Ask</a> "
                "<a id='mail-app' href='mailto:secret@example.com?subject=pw'>Mail</a> "
                "<a id='news-app' href='news:comp.lang'>News</a> "
                "<iframe id='sub' src='/sub-a'></iframe>"
            )
        elif self.path in ("/sub-a", "/sub-b"):
            body = f"<!doctype html><title>{self.path}</title><p>{self.path}</p>"
        else:
            body = PAGE % (self.path, self.path)
        try: self.wfile.write(body.encode())
        except (BrokenPipeError, ConnectionResetError): pass
    def log_message(self, *args): pass

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=server.serve_forever, daemon=True).start()
url = "http://127.0.0.1:" + str(server.server_port)

def command(value):
    with commands.open("a") as file:
        file.write(value + "\n")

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
    process = subprocess.Popen([str(executable), "-mcpEnabled", "YES", "-mcpApprovesAgents", "YES", "-mcpAllowsScripts", "YES"],
                               env=environment, stdout=log, stderr=log)
    ours.add(str(process.pid))
    marker = ("pid " + str(process.pid) + " reads commands from CRA_COMMAND_FILE").encode()
    eventually(lambda: marker in (folder / "browser.log").read_bytes(), 30)
    eventually(listening, 30)

def quit_browser():
    if process is not None and process.poll() is None:
        command("cra://debug?quit=1")
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill(); process.wait()
            raise AssertionError("Browser did not quit cleanly")

class Client:
    def __init__(self, timeout=125):
        self.proc = subprocess.Popen([str(executable), "--mcp", str(socket_path)],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.next_id = 0
        self.timeout = timeout
        clients.append(self)
        result = self.call("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                         "clientInfo": {"name": "cra-integration", "version": "1"}})
        assert "result" in result, result
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()
    def call(self, method, params=None):
        self.next_id += 1
        request = {"jsonrpc": "2.0", "id": self.next_id, "method": method}
        if params is not None:
            request["params"] = params
        self.proc.stdin.write(json.dumps(request).encode() + b"\n")
        self.proc.stdin.flush()
        assert select.select([self.proc.stdout], [], [], self.timeout)[0], "MCP response timeout"
        line = self.proc.stdout.readline()
        if not line:
            raise EOFError("MCP connection closed: " + self.proc.stderr.read().decode(errors="replace"))
        response = json.loads(line)
        assert response["id"] == self.next_id
        return response
    def tool(self, name, arguments=None):
        return self.call("tools/call", {"name": name, "arguments": arguments or {}})
    def close(self):
        if self.proc.poll() is None:
            self.proc.stdin.close()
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

def png_size(data):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    return struct.unpack(">II", data[16:24])

def clean_folders():
    chromium = profile / "Chromium"
    return sorted(p.name for p in chromium.iterdir() if p.name.startswith("Agent Clean ")) if chromium.exists() else []

CLEAN_BASE = "Agent Clean 00000000-0000-0000-0000-000000000000"

def clean_profiles(label, count):
    """Waits until the engine holds `count` clean sessions' profiles (cra://debug?agentCleanProfiles)."""
    def now():
        command("cra://debug?agentCleanProfiles=" + label)
        time.sleep(0.5)
        lines = [l for l in (folder / "browser.log").read_text(errors="replace").splitlines() if "agent clean profiles " + label + ": " in l]
        return bool(lines) and lines[-1].endswith(": " + str(count))
    return eventually(now, 75)

def cra_pids():
    found = subprocess.run(["pgrep", "-f", str(executable)], capture_output=True, text=True).stdout.split()
    mine = {str(c.proc.pid) for c in clients}
    # Nor the filter lists' helper (ChromiumFilterLists), which a Cra runs from its own program for a moment as it starts.
    return [pid for pid in found if pid not in mine and still_ours(pid)]

# The Cra processes this test started (launched, or opened by a bridge while no other Cra ran): the only ones it stops.
ours = set()

def still_ours(pid):
    """A pid this test started that is still that Cra, not a process that got its number since."""
    args = subprocess.run(["ps", "-o", "args=", "-p", pid], capture_output=True, text=True).stdout
    return str(executable) in args and "--mcp" not in args and "chrome-extension://" not in args

def defaults(*arguments):
    return subprocess.run(["defaults", *arguments], capture_output=True, text=True)

def running_copies():
    """Every running Cra of this bundle, however it was started (Launch Services knows them all, as the bridge asks)."""
    return subprocess.run(["lsappinfo", "find", "bundleid=" + bundle_id], capture_output=True, text=True).stdout.split()

if cra_pids() or running_copies():
    server.shutdown()
    raise SystemExit("quit every copy of " + app.name + " first: this test won't stop a Cra it didn't start")
saved_enabled = None
saved_scripting = None
try:
    launch()
    client = Client()
    tools = [t["name"] for t in client.call("tools/list")["result"]["tools"]]
    check("page_viewport is advertised", "page_viewport" in tools)

    # Sizes ---------------------------------------------------------------------------------------------------------
    phone = value(client.tool("tab_open", {"url": url + "/phone", "windowless": True, "width": 390, "height": 844,
                                           "deviceScaleFactor": 3, "mobile": True}))
    check("tab_open reports the size it gave", phone["viewport"] == {"width": 390, "height": 844, "deviceScaleFactor": 3, "mobile": True})
    check("tab_open omits colorScheme when not given", "colorScheme" not in phone)
    tab = phone["tabId"]
    ready(client, tab)
    check("a sized page lays out at its size", js(client, tab, "[innerWidth,innerHeight,devicePixelRatio]") == [390, 844, 3])
    check("its scripts never see 1280x800 first", js(client, tab, "loadSize") == [390, 844])
    check("media queries and screen agree", js(client, tab, "[matchMedia('(max-width:400px)').matches, screen.width, screen.height]") == [True, 390, 844])
    check("the phone layout hides the wide one", js(client, tab, "getComputedStyle(document.getElementById('wide')).display") == "none")
    narrow = value(client.tool("page_viewport", {"tabId": tab, "width": 280}))
    check("page_viewport keeps what it isn't given", narrow["width"] == 280 and narrow["height"] == 844 and narrow["mobile"] is True and narrow["deviceScaleFactor"] == 3)
    check("page_viewport reports the layout the page has", narrow["layoutWidth"] == 280 and narrow["emulated"] is True, narrow)
    check("the page sees the narrow phone", js(client, tab, "innerWidth") == 280)
    check("no sideways scrolling at 280", js(client, tab, "document.documentElement.scrollWidth<=innerWidth") is True)
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/next"}))
    eventually(lambda: js(client, tab, "location.pathname") == "/next")
    value(client.tool("page_wait", {"tabId": tab}))
    check("the size holds across navigation", js(client, tab, "[innerWidth,loadSize[0]]") == [280, 280])
    shot = client.tool("page_screenshot", {"tabId": tab, "format": "png"})
    width, height = png_size(base64.b64decode(shot["result"]["content"][0]["data"]))
    check("the screenshot is the phone's shape", abs(width / height - 280 / 844) < .02, (width, height))
    full = client.tool("page_screenshot", {"tabId": tab, "fullPage": True})
    check("a full-page capture works on a sized page", full["result"]["content"][0]["type"] == "image")
    check("a full-page capture leaves the size", js(client, tab, "innerWidth") == 280)
    desktop = value(client.tool("page_viewport", {"tabId": tab, "width": 1366, "height": 768, "deviceScaleFactor": 1, "mobile": False}))
    check("the desktop width", desktop["layoutWidth"] == 1366 and js(client, tab, "[innerWidth,innerHeight]") == [1366, 768], desktop)
    back = value(client.tool("page_viewport", {"tabId": tab, "reset": True}))
    seen = js(client, tab, "[innerWidth,innerHeight,devicePixelRatio]")
    check("reset goes back to 1280x800", back["emulated"] is False and seen[:2] == [1280, 800], (back, seen))
    plain = value(client.tool("tab_open", {"url": url + "/plain", "windowless": True}))
    check("a page opened without a size reports none", "viewport" not in plain)
    check("and omits colorScheme when not given", "colorScheme" not in plain)
    ready(client, plain["tabId"])
    plain_seen = js(client, plain["tabId"], "[innerWidth,innerHeight,devicePixelRatio]")
    check("and is 1280x800", plain_seen[:2] == [1280, 800], plain_seen)
    check("reset leaves the pixel ratio a page has without a size", seen[2] == plain_seen[2], (seen, plain_seen))
    command("cra://open?url=" + quote(url + "/signed-in", safe=""))
    sidebar = eventually(lambda: next((t["id"] for t in tabs(client) if t.get("url") == url + "/signed-in"), None))
    ready(client, sidebar)
    check("page_viewport refuses a sidebar tab", "windowless" in (failure(client.tool("page_viewport", {"tabId": sidebar, "width": 390})) or ""))
    check("a sidebar tab takes no size", "windowless=true" in (failure(client.tool("tab_open", {"url": url + "/x", "width": 390})) or ""))
    other = Client()
    check("another connection can't size this one's page", failure(other.tool("page_viewport", {"tabId": tab, "width": 390})) is not None)
    check("another connection can't set colorScheme on this one's page", failure(other.tool("page_viewport", {"tabId": tab, "colorScheme": "dark"})) is not None)

    # Color scheme --------------------------------------------------------------------------------------------------
    plain_dark, plain_light = js(client, plain["tabId"], "[matchMedia('(prefers-color-scheme: dark)').matches, matchMedia('(prefers-color-scheme: light)').matches]")
    opposite = "light" if plain_dark else "dark"

    opp_open = value(client.tool("tab_open", {"url": url + "/opp-open", "windowless": True, "colorScheme": opposite}))
    ready(client, opp_open["tabId"])
    check("colorScheme opposite of host applies from initial load",
          opp_open.get("colorScheme") == opposite
          and js(client, opp_open["tabId"], "[loadDark, matchMedia('(prefers-color-scheme: ' + " + json.dumps(opposite) + " + ')').matches]") == [opposite == "dark", True],
          opp_open)
    value(client.tool("tab_close", {"tabId": opp_open["tabId"]}))

    dark_only = value(client.tool("tab_open", {"url": url + "/dark-only", "windowless": True, "colorScheme": "dark"}))
    check("colorScheme-only tab_open reports colorScheme without viewport", "viewport" not in dark_only and dark_only.get("colorScheme") == "dark", dark_only)
    dark_tab = dark_only["tabId"]
    ready(client, dark_tab)
    check("colorScheme-only tab sees dark from first script and keeps 1280x800 and native DPR",
          js(client, dark_tab, "[innerWidth, innerHeight, devicePixelRatio, loadDark, matchMedia('(prefers-color-scheme: dark)').matches, getComputedStyle(document.getElementById('scheme')).color]")
          == [1280, 800, plain_seen[2], True, True, "rgb(240, 241, 242)"])
    light_only = value(client.tool("page_viewport", {"tabId": dark_tab, "colorScheme": "light"}))
    check("page_viewport colorScheme-only switch keeps native DPR",
          light_only.get("colorScheme") == "light" and light_only["emulated"] is True
          and js(client, dark_tab, "[devicePixelRatio, matchMedia('(prefers-color-scheme: light)').matches]") == [plain_seen[2], True], light_only)
    cleared_only = value(client.tool("page_viewport", {"tabId": dark_tab, "colorScheme": "no-preference"}))
    check("page_viewport colorScheme=no-preference clears emulation on an unsized page",
          "colorScheme" not in cleared_only and cleared_only["emulated"] is False
          and js(client, dark_tab, "[devicePixelRatio, matchMedia('(prefers-color-scheme: dark)').matches, matchMedia('(prefers-color-scheme: light)').matches]")
          == [plain_seen[2], plain_dark, plain_light], cleared_only)
    value(client.tool("tab_close", {"tabId": dark_tab}))

    combo = value(client.tool("tab_open", {"url": url + "/combo", "windowless": True, "width": 390, "height": 844,
                                           "deviceScaleFactor": 3, "mobile": True, "colorScheme": "dark"}))
    check("combined tab_open keeps 4-key viewport and adds colorScheme",
          combo.get("viewport") == {"width": 390, "height": 844, "deviceScaleFactor": 3, "mobile": True} and combo.get("colorScheme") == "dark",
          combo)
    combo_tab = combo["tabId"]
    ready(client, combo_tab)
    check("combined tab_open applies size and dark from initial load",
          js(client, combo_tab, "[innerWidth, innerHeight, devicePixelRatio, loadSize[0], loadSize[1], loadDark]") == [390, 844, 3, 390, 844, True])
    value(client.tool("page_navigate", {"tabId": combo_tab, "url": url + "/combo-next"}))
    eventually(lambda: js(client, combo_tab, "location.pathname") == "/combo-next")
    value(client.tool("page_wait", {"tabId": combo_tab}))
    check("colorScheme holds across navigation",
          js(client, combo_tab, "[innerWidth, loadSize[0], loadDark, matchMedia('(prefers-color-scheme: dark)').matches]") == [390, 390, True, True])
    combo_full = client.tool("page_screenshot", {"tabId": combo_tab, "fullPage": True})
    check("full-page capture keeps dark colorScheme and size",
          not combo_full["result"].get("isError") and combo_full["result"]["content"][0]["type"] == "image"
          and js(client, combo_tab, "[innerWidth, matchMedia('(prefers-color-scheme: dark)').matches, getComputedStyle(document.getElementById('scheme')).color]")
          == [390, True, "rgb(240, 241, 242)"], combo_full)

    to_light = value(client.tool("page_viewport", {"tabId": combo_tab, "colorScheme": "light"}))
    check("page_viewport switches to light while keeping phone size",
          to_light["width"] == 390 and to_light["height"] == 844 and to_light["deviceScaleFactor"] == 3
          and to_light["mobile"] is True and to_light.get("colorScheme") == "light" and to_light["emulated"] is True
          and js(client, combo_tab, "[innerWidth, matchMedia('(prefers-color-scheme: dark)').matches, matchMedia('(prefers-color-scheme: light)').matches]") == [390, False, True],
          to_light)
    value(client.tool("page_navigate", {"tabId": combo_tab, "url": url + "/combo-light"}))
    eventually(lambda: js(client, combo_tab, "location.pathname") == "/combo-light")
    value(client.tool("page_wait", {"tabId": combo_tab}))
    light_full = client.tool("page_screenshot", {"tabId": combo_tab, "fullPage": True})
    check("light colorScheme persists across navigation and full-page capture",
          not light_full["result"].get("isError")
          and js(client, combo_tab, "[innerWidth, loadDark, matchMedia('(prefers-color-scheme: light)').matches]") == [390, False, True],
          light_full)

    resized_same_scheme = value(client.tool("page_viewport", {"tabId": combo_tab, "width": 500}))
    check("size-only page_viewport keeps active colorScheme",
          resized_same_scheme["width"] == 500 and resized_same_scheme.get("colorScheme") == "light"
          and js(client, combo_tab, "[innerWidth, matchMedia('(prefers-color-scheme: light)').matches]") == [500, True],
          resized_same_scheme)
    value(client.tool("page_viewport", {"tabId": combo_tab, "width": 390}))

    to_none = value(client.tool("page_viewport", {"tabId": combo_tab, "colorScheme": "no-preference"}))
    check("no-preference restores browser appearance while keeping width 390",
          "colorScheme" not in to_none and to_none["emulated"] is True and to_none["width"] == 390
          and js(client, combo_tab, "[innerWidth, matchMedia('(prefers-color-scheme: dark)').matches, matchMedia('(prefers-color-scheme: light)').matches]")
          == [390, plain_dark, plain_light], to_none)
    flipped = value(client.tool("page_viewport", {"tabId": combo_tab, "colorScheme": opposite}))
    restored_none = value(client.tool("page_viewport", {"tabId": combo_tab, "colorScheme": "no-preference"}))
    check("no-preference flips back from opposite of host appearance while keeping width 390",
          flipped.get("colorScheme") == opposite and "colorScheme" not in restored_none and restored_none["emulated"] is True
          and js(client, combo_tab, "[innerWidth, matchMedia('(prefers-color-scheme: dark)').matches, matchMedia('(prefers-color-scheme: light)').matches]")
          == [390, plain_dark, plain_light], (flipped, restored_none))

    # page_viewport works inside page_batch.
    batched = client.tool("page_batch", {"tabId": combo_tab, "steps": [
        {"tool": "page_viewport", "arguments": {"width": 412, "height": 915, "colorScheme": opposite}},
        {"tool": "page_styles", "arguments": {"selector": "#scheme", "properties": ["color"]}},
    ]})
    check("page_batch with page_viewport succeeds", not batched["result"].get("isError"), batched)
    batch_texts = [c["text"] for c in batched["result"]["content"] if c["type"] == "text"]
    batch_vp = json.loads(batch_texts[0].removeprefix("1. page_viewport: "))
    batch_styles = json.loads(batch_texts[1].removeprefix("2. page_styles: "))
    check("page_viewport inside page_batch updates viewport and styles",
          len(batch_texts) == 2 and batch_vp["width"] == 412 and batch_vp["height"] == 915
          and batch_vp["layoutWidth"] == 412 and batch_vp.get("colorScheme") == opposite and batch_vp["emulated"] is True
          and batch_styles["computed"]["color"] == ("rgb(11, 22, 33)" if opposite == "light" else "rgb(240, 241, 242)"),
          batch_texts)

    combo_back = value(client.tool("page_viewport", {"tabId": combo_tab, "reset": True}))
    combo_seen = js(client, combo_tab, "[innerWidth, innerHeight, devicePixelRatio, matchMedia('(prefers-color-scheme: dark)').matches, matchMedia('(prefers-color-scheme: light)').matches]")
    check("reset=true restores 1280x800, native DPR, and browser color scheme",
          "colorScheme" not in combo_back and combo_back["emulated"] is False
          and combo_back["width"] == 1280 and combo_back["height"] == 800
          and combo_seen == [1280, 800, plain_seen[2], plain_dark, plain_light],
          (combo_back, combo_seen))

    # page_viewport + page_styles work with JS execution turned off (mcpScripts=off).
    command("cra://debug?mcpScripts=off")
    eventually(lambda: "page_evaluate" not in [t["name"] for t in client.call("tools/list")["result"]["tools"]])
    no_js_dark = value(client.tool("page_viewport", {"tabId": combo_tab, "width": 390, "colorScheme": "dark"}))
    styles_dark = value(client.tool("page_styles", {"tabId": combo_tab, "selector": "#scheme", "properties": ["color"]}))
    styles_wide_hidden = value(client.tool("page_styles", {"tabId": combo_tab, "selector": "#wide", "properties": ["display"]}))
    no_js_light = value(client.tool("page_viewport", {"tabId": combo_tab, "width": 600, "colorScheme": "light"}))
    styles_light = value(client.tool("page_styles", {"tabId": combo_tab, "selector": "#scheme", "properties": ["color"]}))
    styles_wide_shown = value(client.tool("page_styles", {"tabId": combo_tab, "selector": "#wide", "properties": ["display"]}))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: "page_evaluate" in [t["name"] for t in client.call("tools/list")["result"]["tools"]])
    check("page_viewport + page_styles work when page_evaluate is off",
          no_js_dark.get("colorScheme") == "dark" and no_js_dark["layoutWidth"] == 390
          and styles_dark["computed"]["color"] == "rgb(240, 241, 242)" and styles_wide_hidden["computed"]["display"] == "none"
          and no_js_light.get("colorScheme") == "light" and no_js_light["layoutWidth"] == 600
          and styles_light["computed"]["color"] == "rgb(11, 22, 33)" and styles_wide_shown["computed"]["display"] == "block",
          {"dark": styles_dark, "light": styles_light})

    # Refusals and no-preference open.
    no_pref_open = value(client.tool("tab_open", {"url": url + "/no-pref", "windowless": True, "colorScheme": "no-preference"}))
    check("tab_open colorScheme=no-preference omits viewport and colorScheme",
          "viewport" not in no_pref_open and "colorScheme" not in no_pref_open, no_pref_open)
    value(client.tool("tab_close", {"tabId": no_pref_open["tabId"]}))
    check("a sidebar tab takes no colorScheme",
          "windowless=true" in (failure(client.tool("tab_open", {"url": url + "/x", "colorScheme": "dark"})) or ""))
    check("page_viewport refuses colorScheme on a sidebar tab",
          "windowless" in (failure(client.tool("page_viewport", {"tabId": sidebar, "colorScheme": "dark"})) or ""))
    check("invalid colorScheme on page_viewport is refused",
          "colorScheme must be one of" in (failure(client.tool("page_viewport", {"tabId": combo_tab, "colorScheme": "sepia"})) or ""))
    check("invalid colorScheme on tab_open is refused",
          "colorScheme must be one of" in (failure(client.tool("tab_open", {"url": url + "/x", "windowless": True, "colorScheme": "sepia"})) or ""))
    check("reset=true combined with colorScheme is refused",
          "reset=true" in (failure(client.tool("page_viewport", {"tabId": combo_tab, "reset": True, "colorScheme": "dark"})) or ""))
    check("empty page_viewport is refused",
          "page_viewport needs" in (failure(client.tool("page_viewport", {"tabId": combo_tab})) or ""))
    value(client.tool("tab_close", {"tabId": combo_tab}))

    # Empty profile -------------------------------------------------------------------------------------------------
    # /signed-in set an HttpOnly cookie in the user's profile; the next request there carries it.
    signed = value(client.tool("tab_open", {"url": url + "/again", "windowless": True}))["tabId"]
    ready(client, signed)
    check("a normal windowless page is signed in", "who=user" in cookies_seen["/again"][-1])
    first = value(client.tool("tab_open", {"url": url + "/fresh", "windowless": True, "clean": True, "width": 390}))
    check("tab_open says the page is clean", first.get("clean") is True and first["viewport"]["width"] == 390)
    ready(client, first["tabId"])
    check("a clean page sends none of the user's cookies", cookies_seen["/fresh"][-1] == "")
    check("a clean page can be sized too", js(client, first["tabId"], "innerWidth") == 390)
    check("a clean page starts with empty storage", js(client, first["tabId"], "localStorage.length") == 0)
    js(client, first["tabId"], "document.cookie='visit=agent; path=/'; localStorage.setItem('k','v'); 1")
    second = value(client.tool("tab_open", {"url": url + "/fresh-again", "windowless": True, "clean": True}))["tabId"]
    ready(client, second)
    check("a connection's clean pages share their profile", cookies_seen["/fresh-again"][-1] == "visit=agent" and js(client, second, "localStorage.getItem('k')") == "v")
    stranger = value(other.tool("tab_open", {"url": url + "/fresh-other", "windowless": True, "clean": True}))["tabId"]
    ready(other, stranger)
    check("another connection's clean profile is its own", cookies_seen["/fresh-other"][-1] == "" and js(other, stranger, "localStorage.getItem('k')") is None)
    check("the user's tabs don't get the clean page's cookie", js(client, sidebar, "document.cookie").find("visit=agent") < 0)
    # On the user's profile there would be no folder at all, and a clean page could read its saved passwords.
    check("clean pages are made on an empty profile of Cra's own", clean_folders() == [CLEAN_BASE], clean_folders())
    check("each connection has a clean profile", clean_profiles("two", 2))
    check("clean needs windowless", failure(client.tool("tab_open", {"url": url + "/x", "clean": True})) == "clean=true needs windowless=true.")
    check("clean takes no space", "space doesn't apply" in (failure(client.tool("tab_open", {"url": url + "/x", "windowless": True, "clean": True, "space": "Space"})) or ""))
    # Windowless agent pages block external app links without handing them to macOS.
    ext_tab = value(client.tool("tab_open", {"url": url + "/external-links", "windowless": True}))["tabId"]
    ready(client, ext_tab)
    ask_res = client.tool("page_click", {"tabId": ext_tab, "selector": "#ask-app"})
    ask_sc = ask_res["result"].get("structuredContent", {})
    ask_text = ask_res["result"]["content"][0]["text"]
    ask_tab = next(t for t in tabs(client) if t["id"] == ext_tab)
    check("windowless page reports blocked macappstore external link without asking",
          ask_sc.get("blocker") == {"kind": "external_app", "state": "blocked", "scheme": "macappstore:"}
          and ask_tab.get("blocker") == {"kind": "external_app", "state": "blocked", "scheme": "macappstore:"}
          and "token=xyz" not in ask_text and "token=xyz" not in json.dumps(ask_tab)
          and "already asking" not in (folder / "browser.log").read_text(errors="replace"),
          {"sc": ask_sc, "tab": ask_tab})
    mail_res = client.tool("page_click", {"tabId": ext_tab, "selector": "#mail-app"})
    mail_sc = mail_res["result"].get("structuredContent", {})
    mail_text = mail_res["result"]["content"][0]["text"]
    mail_tab = next(t for t in tabs(client) if t["id"] == ext_tab)
    log_after_mail = (folder / "browser.log").read_text(errors="replace")
    check("windowless page blocks mailto without opening Mail and redacts recipient",
          mail_sc.get("blocker") == {"kind": "external_app", "state": "blocked", "scheme": "mailto:"}
          and mail_tab.get("blocker") == {"kind": "external_app", "state": "blocked", "scheme": "mailto:"}
          and "secret@example.com" not in mail_text and "secret@example.com" not in json.dumps(mail_tab)
          and "blocked external app link mailto:" in log_after_mail
          and "opens Mail for mailto:" not in log_after_mail,
          {"sc": mail_sc, "tab": mail_tab})
    news_res = client.tool("page_click", {"tabId": ext_tab, "selector": "#news-app"})
    news_sc = news_res["result"].get("structuredContent", {})
    check("windowless page blocks news external link",
          news_sc.get("blocker") == {"kind": "external_app", "state": "blocked", "scheme": "news:"},
          news_sc)
    # Subframe navigation must not clear the top-level page's blocker.
    js(client, ext_tab, "document.getElementById('sub').src = '/sub-b'; 1")
    eventually(lambda: js(client, ext_tab, "document.getElementById('sub').contentDocument && document.getElementById('sub').contentDocument.location.pathname == '/sub-b'"))
    sub_tab = next(t for t in tabs(client) if t["id"] == ext_tab)
    check("subframe navigation preserves external link blocker",
          sub_tab.get("blocker") == {"kind": "external_app", "state": "blocked", "scheme": "news:"},
          sub_tab)
    # Main-frame navigation clears the blocker.
    value(client.tool("page_navigate", {"tabId": ext_tab, "url": url + "/plain"}))
    eventually(lambda: "blocker" not in next(t for t in tabs(client) if t["id"] == ext_tab))
    check("main-frame navigation clears external link blocker", True)
    value(client.tool("tab_close", {"tabId": ext_tab}))
    other.close()
    # #2273: five ended sessions still held 2.4 GB.
    check("a clean profile goes with its connection", clean_profiles("one", 1))
    client.close()
    check("none stays when the last agent is gone", clean_profiles("none", 0))
    quit_browser()
    check("the empty profile's folder stays until Chromium quits", clean_folders() == [CLEAN_BASE])
    launch()
    check("the next launch removes it", clean_folders() == [])
    check("and keeps the user's profile", (profile / "Chromium" / "Default").exists())
    quit_browser()

    # Opened by an agent --------------------------------------------------------------------------------------------
    # The bridge opens Cra through Launch Services, which passes none of this script's arguments: the opened Cra reads
    # Allow local agents from its preferences, and the approval from mcp.json in the data folder the socket is in.
    saved = defaults("read", bundle_id, "mcpEnabled")
    saved_enabled = saved.stdout.strip() if saved.returncode == 0 else ""
    (profile / "mcp.json").write_text(json.dumps({"approvesAgents": True, "allowsScripts": True}))
    check("no Cra is running", not cra_pids() and not listening())
    # With Allow local agents off the bridge opens nothing: it fails at once and says where the switch is.
    defaults("write", bundle_id, "mcpEnabled", "-bool", "NO")
    started = time.monotonic()
    off = subprocess.run([str(executable), "--mcp", str(socket_path)], input=b"", capture_output=True, timeout=30)
    took = time.monotonic() - started
    check("with agents off the bridge fails at once", off.returncode == 1 and took < 5 and b"Agents are turned off" in off.stderr,
          [off.returncode, round(took, 1), off.stderr.decode(errors="replace")[-300:]])
    time.sleep(1)
    check("and opens no Cra", not cra_pids(), cra_pids())
    defaults("write", bundle_id, "mcpEnabled", "-bool", "YES")
    # #2567 (locked by MCPWindowlessOptionsTests): Cra restarts under a connected agent, as into an update. The bridge
    # stays, and a call made while Cra is gone waits for the Cra that comes back instead of opening a second one.
    launch()
    lasting = Client(timeout=60)
    check("an agent works before the restart", lasting.tool("tabs_list").get("result") is not None)
    quit_browser()
    check("its bridge stays when Cra quits", lasting.proc.poll() is None)
    check("and still lists the tools", len(lasting.call("tools/list")["result"]["tools"]) > 30)
    during = {}
    waiting = threading.Thread(target=lambda: during.update(lasting.tool("tabs_list")))
    waiting.start()
    time.sleep(3)
    check("a call made meanwhile opens no Cra", waiting.is_alive() and not cra_pids(), [during, cra_pids()])
    launch()
    waiting.join(timeout=30)
    check("the call reaches the Cra that came back", during.get("result", {}).get("isError") is not True and "result" in during, during)
    check("which is the only one", cra_pids() == [str(process.pid)], cra_pids())
    again = value(lasting.tool("tab_open", {"url": url + "/after", "windowless": True, "width": 390}))["tabId"]
    ready(lasting, again)
    check("and the agent works in it", js(lasting, again, "innerWidth") == 390)
    process.kill()
    process.wait()
    launch()
    check("the same after a crash", value(lasting.tool("tabs_list")) is not None and lasting.proc.poll() is None)
    # Take Over (the pill's Stop) is the user ending this agent in a Cra that goes on: the bridge ends with it.
    value(lasting.tool("tab_open", {"url": url + "/stopped", "select": True}))
    command("cra://debug?mcpStop=1")
    check("Take Over still ends the agent for good", eventually(lambda: lasting.proc.poll() is not None, 15))
    quit_browser()
    # Two agents starting together: initialize answers without launching Cra (#1570), then the first tools/call opens
    # Cra and both wait for that one instead of giving up or opening two.
    both = [Client(timeout=60), Client(timeout=60)]
    check("handshake alone opens no Cra", not cra_pids() and not listening())
    results = [None, None]
    def call_tabs(index):
        results[index] = both[index].tool("tabs_list")
    started = time.monotonic()
    starters = [threading.Thread(target=call_tabs, args=(i,)) for i in range(2)]
    for starter in starters: starter.start()
    for starter in starters: starter.join()
    check("the bridge opens Cra and connects", listening(), f"{time.monotonic() - started:.1f}s")
    check("two agents starting together both connect",
          len(both) == 2 and all(r is not None and r.get("result") is not None for r in results), results)
    pids = cra_pids()
    ours.update(pids)
    check("one Cra was opened", len(pids) == 1, pids)
    agent, other = both
    other.close()
    opened = value(agent.tool("tab_open", {"url": url + "/opened", "windowless": True, "width": 390}))["tabId"]
    ready(agent, opened)
    check("the opened Cra works", js(agent, opened, "innerWidth") == 390)
    check("it uses the socket's data folder", (profile / "Chromium").exists() and listening())
    frontmost = subprocess.run(["osascript", "-e", "tell application \"System Events\" to get unix id of first process whose frontmost is true"],
                               capture_output=True, text=True).stdout.strip()
    # By process: the user's own Cra, which may be in front, has the same name.
    check("it didn't come to the front", frontmost.isdigit() and frontmost not in pids, frontmost)
    log_text = lambda: (profile / "cra.log").read_text(errors="replace") if (profile / "cra.log").exists() else ""
    # Coming to the front isn't the user taking over (macOS hands the front to a hidden app when another quits): only a
    # click, a keypress or Take Over is.
    front = subprocess.run(["lsappinfo", "info", "-only", "bundleid", subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()],
                           capture_output=True, text=True).stdout
    before = next((m.group(1) for m in [re.search(r'bundleID="([^"]+)"', front)] if m), None)
    subprocess.run(["osascript", "-e", f'tell application "{app}" to activate'], capture_output=True)
    time.sleep(1)
    check("coming to the front alone doesn't make it the user's", "now the user's" not in log_text(), log_text()[-1000:])
    # Back to the app that was in front, so a keypress meant for it doesn't land in this Cra and make it the user's.
    if before and before != bundle_id:
        subprocess.run(["osascript", "-e", f'tell application id "{before}" to activate'], capture_output=True)
    agent.close()
    eventually(lambda: not cra_pids(), 45)
    check("it quits once no agent is connected", "no agent is connected, quitting" in log_text(), log_text()[-2000:])
    check("a second agent connecting reopens it", Client(timeout=60).tool("tabs_list").get("result") is not None)
    ours.update(cra_pids())
    clients[-1].close()
    eventually(lambda: not cra_pids(), 45)
    # The user taking over (⌘. or the pill's Take Over) makes it theirs, so it stays after the agent goes. ⌘. never
    # reaches a local event monitor: a ⌘ key a page has goes from Chrome's application straight to its window. Pressed
    # here as the pill's Stop (cra://debug?mcpStop=1), the same takeover with no key event at all.
    saved = defaults("read", bundle_id, "scriptingURLs")
    saved_scripting = saved.stdout.strip() if saved.returncode == 0 else ""
    defaults("write", bundle_id, "scriptingURLs", "-bool", "YES")
    taker = Client(timeout=60)
    taken = value(taker.tool("tab_open", {"url": url + "/taken", "select": True}))["tabId"]
    ours.update(cra_pids())
    ready(taker, taken)
    eventually(lambda: "mcp pill shows:" in log_text(), 15)
    subprocess.run(["open", "-g", "-a", str(app), "cra://debug?mcpStop=1"], capture_output=True)
    check("taking over ends the agent's session", eventually(lambda: taker.proc.poll() is not None, 15), log_text()[-1500:])
    check("taking over makes it the user's", "now the user's" in log_text(), log_text()[-1500:])
    taker.close()
    time.sleep(20)
    check("so it stays once no agent is connected", bool(cra_pids()) and "no agent is connected, quitting" not in log_text(), log_text()[-1500:])
    subprocess.run(["osascript", "-e", f'tell application "{app}" to quit'], capture_output=True)
    eventually(lambda: not cra_pids(), 30)
    # A copy on another data folder running (a test copy, another session's build) never answers this folder's socket:
    # the bridge opens its own copy beside it at once, rather than waiting 45 s for that one.
    other_folder = folder / "other"
    other_folder.mkdir()
    (other_folder / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
    other = subprocess.Popen([str(executable)], env=dict(os.environ, CRA_DATA_DIR=str(other_folder), CRA_TEST_BACKGROUND="1"),
                             stdout=log, stderr=log)
    ours.add(str(other.pid))
    eventually(lambda: (other_folder / "cra.log").exists() and "launch: opened" in (other_folder / "cra.log").read_text(errors="replace"), 30)
    check("no Cra listens on this folder", not listening())
    beside = Client(timeout=60)
    check("handshake beside another copy opens no Cra", not listening() and cra_pids() == [str(other.pid)])
    started = time.monotonic()
    beside_ok = beside.tool("tabs_list").get("result") is not None
    took = time.monotonic() - started
    check("with a copy on another folder running, the bridge opens its own", beside_ok and listening() and took < 20, f"{took:.1f}s")
    pids = cra_pids()
    ours.update(pids)
    check("so two copies run", len(pids) == 2 and str(other.pid) in pids, pids)
    beside.close()
    eventually(lambda: cra_pids() == [str(other.pid)], 45)
    check("the copy it opened quits once its agent is done, and the other stays", other.poll() is None)
    other.terminate()
    other.wait(timeout=30)
    print(f"PASS all windowless and launch checks", flush=True)
finally:
    for c in clients:
        try: c.close()
        except Exception: pass
    try: quit_browser()
    except Exception as error: print("cleanup:", error)
    for pid in ours:
        if still_ours(pid):
            subprocess.run(["kill", pid])
    if saved_enabled is not None:
        if saved_enabled == "":
            defaults("delete", bundle_id, "mcpEnabled")
        else:
            defaults("write", bundle_id, "mcpEnabled", "-bool", "YES" if saved_enabled == "1" else "NO")
    if saved_scripting is not None:
        if saved_scripting == "":
            defaults("delete", bundle_id, "scriptingURLs")
        else:
            defaults("write", bundle_id, "scriptingURLs", "-bool", "YES" if saved_scripting == "1" else "NO")
    server.shutdown()
