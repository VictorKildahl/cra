#!/usr/bin/env python3
"""Real-app MCP regression suite. Uses only a temporary profile and local HTTP fixture."""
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
from urllib.parse import quote
import zlib

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/CraDev.app")
parser.add_argument("--pause-before-input", action="store_true", help="Wait for a start-input file after focusing the test window.")
parser.add_argument("--hold", action="store_true", help="Keep the isolated instance for a real MCP client; Ctrl-C cleans up.")
options = parser.parse_args()
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    info = plistlib.load(file)
executable = app / "Contents/MacOS" / info["CFBundleExecutable"]
bundle_id = info["CFBundleIdentifier"]
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-integration-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
downloads_dir = folder / "downloads"
downloads_dir.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
commands = folder / "commands"
commands.touch()
socket_path = profile / "mcp.sock"
log = (folder / "browser.log").open("ab")
process = None
clients = []
checks = []
seen_paths = set()
download_hits = {}
download_hits_lock = threading.Lock()
slow_download_started = threading.Event()
slow_download_release = threading.Event()
slow_download_finished = threading.Event()
other_tab_in_window = threading.Event()
other_tab_release = threading.Event()

def check(name, condition, detail=None):
    assert condition, name if detail is None else f"{name}: {detail}"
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

def decode_png(data):
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos = 8
    width = height = color_type = None
    idat = bytearray()
    while pos + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        chunk = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
            assert bit_depth == 8 and color_type in (2, 6) and interlace == 0, (bit_depth, color_type, interlace)
        elif kind == b"IDAT":
            idat.extend(chunk)
        elif kind == b"IEND":
            break
    assert width and height, "missing IHDR"
    raw = zlib.decompress(bytes(idat))
    bpp = 3 if color_type == 2 else 4
    stride = width * bpp
    rows = []
    offset = 0
    for _ in range(height):
        flt = raw[offset]
        offset += 1
        line = bytearray(raw[offset:offset + stride])
        offset += stride
        prev = rows[-1] if rows else bytes(stride)
        if flt == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif flt == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif flt == 3:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif flt == 4:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        elif flt != 0:
            raise AssertionError("unsupported PNG filter " + str(flt))
        rows.append(bytes(line))
    def pixel(x, y):
        row = rows[y]
        i = x * bpp
        return row[i], row[i + 1], row[i + 2]
    return width, height, pixel

class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        seen_paths.add(self.path)
        if self.path == "/slow-navigation": time.sleep(.5)
        page = (Path(__file__).parent / "Fixtures/MCP/index.html").read_text()
        if self.path == "/transfers":
            page = (Path(__file__).parent / "Fixtures/MCP/transfers.html").read_text()
        if self.path == "/secret":
            page = "<title>Private MCP fixture</title><h1>Private content</h1>"
        if self.path == "/screenshot-scrolled":
            page = (
                '<!doctype html><meta charset="utf-8"><title>Scrolled screenshot fixture</title>'
                '<style>html,body{margin:0;padding:0;background:#fff}body{height:2600px;position:relative}'
                '#red-box{position:absolute;left:120px;top:1100px;width:200px;height:120px;background:#ff0000}'
                '#hidden-box{display:none}#zero-box{position:absolute;left:20px;top:20px;width:0;height:0}</style>'
                '<div id="red-box"></div><div id="hidden-box"></div><div id="zero-box"></div>'
                '<div class="dup"></div><div class="dup"></div>'
            )
        if self.path == "/read-selector":
            many_links = (
                '<a href="/hidden-before-1" style="display:none">Hidden Before 1</a>'
                '<a href="/hidden-before-2" style="visibility:hidden">Hidden Before 2</a>'
                '<a href="/hidden-before-3" style="opacity:0">Hidden Before 3</a>'
                + '<a href="/item-0">' + ('x' * 149) + '🦊</a>'
                + ''.join(f'<a href="/item-{i}">Item {i}</a>' for i in range(1, 60))
            )
            page = (
                '<!doctype html><meta charset="utf-8"><title>Scoped read fixture</title>'
                '<main>'
                '<article id="target-article">'
                '<h1>Scoped Article</h1>'
                '<p>Visible paragraph text.</p>'
                '<a href="/clean-link"><span style="display:none">HIDDEN_SPAN</span>Visible Link</a>'
                '<div style="display:none">SECRET_DISPLAY_NONE<a href="/secret-dn">Secret DN</a></div>'
                '<div style="visibility:hidden">SECRET_VIS_HIDDEN<a href="/secret-vh">Secret VH</a></div>'
                '<div hidden>SECRET_ATTR_HIDDEN<a href="/secret-attr">Secret Attr</a></div>'
                '<div style="content-visibility:hidden">SECRET_CV_HIDDEN<a href="/secret-cv">Secret CV</a></div>'
                '<a href="/secret-op" style="opacity:0">Secret Op</a>'
                '<a href="/secret-dc" style="display:contents"><span style="display:none">SECRET_DC</span>DC Link</a>'
                '<details><summary>Summary Visible</summary><p id="root-closed-details">SECRET_DETAILS_BODY<a href="/secret-det">Secret Det</a></p></details>'
                '<svg id="svg-box"><a id="svg-anchor" href="/secret-svg"><text>SVG Link</text></a></svg>'
                '</article>'
                '<section id="sibling-section"><p>SIBLING_ONLY_TEXT</p><a href="/sibling-link">Sibling Link</a></section>'
                '<a id="root-link" href="/root-dest">Root Link Label</a>'
                f'<section id="many-links">{many_links}</section>'
                '<section id="emoji-long">' + ('a' * 19999) + '🦊' + ('b' * 500) + '</section>'
                '<div class="dup-section">Dup 1</div><div class="dup-section">Dup 2</div>'
                '<div id="root-display-none" style="display:none">SECRET_ROOT_DN<div id="root-ancestor-hidden">SECRET_ROOT_ANC</div></div>'
                '<div id="root-attr-hidden" hidden>SECRET_ROOT_ATTR</div>'
                '<div id="root-until-found" hidden="until-found">SECRET_ROOT_UF</div>'
                '<div id="root-cv-hidden" style="content-visibility:hidden">SECRET_ROOT_CV</div>'
                '<div id="root-display-contents" style="display:contents"><span style="display:none">SECRET_ROOT_DC</span>DC Text</div>'
                '<div id="root-vis-hidden" style="visibility:hidden">SECRET_ROOT_VH</div>'
                '<div id="root-opacity-zero" style="opacity:0">SECRET_ROOT_OP</div>'
                '<div id="shadow-unslotted-host"><div id="root-unslotted">SECRET_ROOT_UNSLOTTED</div></div>'
                '<div id="container-with-input"><p>Public</p><input id="secret-password" type="password" value="SECRET_FIELD_PW"><input id="secret-input" type="text" value="SECRET_FIELD_INPUT"></div>'
                '<div id="container-with-textarea"><p>Public</p><textarea id="secret-textarea">SECRET_FIELD_TEXTAREA</textarea></div>'
                '<div id="container-with-select"><p>Public</p><select id="secret-select"><option selected>SECRET_FIELD_SELECT</option></select></div>'
                '<div id="container-with-ce"><p>Public</p><div id="secret-ce" contenteditable="true">SECRET_FIELD_CE <span id="secret-ce-child">SECRET_FIELD_CE_CHILD</span><span id="secret-ce-false" contenteditable="false">SECRET_FIELD_CE_FALSE</span><a href="/secret-ce-link">Secret CE Link</a></div></div>'
                '<div id="container-with-shadow-input"><p>Public shadow</p></div>'
                '<canvas id="empty-canvas" width="20" height="20"></canvas>'
                '<iframe id="empty-frame" srcdoc="<p>Frame text</p>"></iframe>'
                '</main>'
                '<script>'
                'document.getElementById("shadow-unslotted-host").attachShadow({mode:"open"}).innerHTML="<p>Shadow only</p>";'
                'document.getElementById("container-with-shadow-input").attachShadow({mode:"open"}).innerHTML="<input type=password value=SECRET_FIELD_SHADOW>";'
                '</script>'
            )
        if self.path == "/download-observe":
            page = (
                '<!doctype html><meta charset="utf-8"><title>Download observation fixture</title>'
                '<style>a,button{display:block;margin:8px 0;padding:6px 12px}</style>'
                '<a id="dl-once" href="/download/observed-once.txt">Download once</a>'
                '<a id="dl-slow" href="/download/observed-slow.txt">Download slow</a>'
                '<a id="dl-quiet" href="/download/observed-quiet.txt">Download quiet</a>'
                '<a id="dl-batch" href="/download/observed-batch.txt">Download batch</a>'
                '<a id="dl-cli" href="/download/observed-cli.txt">Download cli</a>'
                '<a id="dl-hidden" href="/download/observed-hidden.txt">Download hidden</a>'
                '<a id="dl-other" href="/download/observed-other.txt">Download other</a>'
                '<button id="noop" type="button">No-op</button>'
                '<button id="release-slow" type="button" onclick="fetch(\'/download/release-slow\')">Release slow</button>'
                '<button id="wait-other" type="button" onclick="fetch(\'/download/wait-other\')">Wait other</button>'
            )
        if self.path in (
            "/download/observed-once.txt",
            "/download/observed-quiet.txt",
            "/download/observed-batch.txt",
            "/download/observed-cli.txt",
            "/download/observed-hidden.txt",
            "/download/observed-other.txt",
        ):
            name = self.path.rsplit("/", 1)[-1]
            with download_hits_lock:
                download_hits[self.path] = download_hits.get(self.path, 0) + 1
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Disposition", f'attachment; filename="{name}"')
            self.end_headers()
            self.wfile.write(f"synthetic:{name}\n".encode())
            return
        if self.path == "/download/observed-slow.txt":
            with download_hits_lock:
                download_hits[self.path] = download_hits.get(self.path, 0) + 1
            part1 = b"a" * 4096
            part2 = b"b" * 4096
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Disposition", 'attachment; filename="observed-slow.txt"')
            self.send_header("Content-Length", str(len(part1) + len(part2)))
            self.end_headers()
            self.wfile.write(part1)
            self.wfile.flush()
            slow_download_started.set()
            slow_download_release.wait(timeout=15)
            self.wfile.write(part2)
            self.wfile.flush()
            slow_download_finished.set()
            return
        if self.path == "/download/release-slow":
            slow_download_release.set()
            slow_download_finished.wait(timeout=15)
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"released")
            return
        if self.path == "/download/wait-other":
            other_tab_in_window.set()
            other_tab_release.wait(timeout=15)
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"done")
            return
        if self.path == "/download/sample.txt":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Disposition", 'attachment; filename="sample.txt"')
            self.end_headers()
            self.wfile.write(b"Cra playground: a local synthetic download.\n")
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(page.encode())
    def log_message(self, *args):
        pass

http = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=http.serve_forever, daemon=True).start()
url = "http://127.0.0.1:" + str(http.server_port)

def command(value):
    with commands.open("a") as file:
        file.write(value + "\n")

def launch(enabled):
    global process
    # localhost is listed as a DRM service, so its pages open in WebKit as Spotify's and Netflix's do (ProtectedMediaSites).
    environment = dict(os.environ, CRA_DATA_DIR=str(profile), CRA_COMMAND_FILE=str(commands),
                       CRA_TEST_BACKGROUND="1", CRA_WEBKIT_HOSTS="localhost", CRA_TEST_DOWNLOADS_DIR=str(downloads_dir))
    process = subprocess.Popen([str(executable), "-mcpEnabled", "YES" if enabled else "NO", "-mcpApprovesAgents", "YES", "-mcpAllowsScripts", "YES"],
                               env=environment, stdout=log, stderr=log)
    marker = ("pid " + str(process.pid) + " reads commands from CRA_COMMAND_FILE").encode()
    eventually(lambda: marker in (folder / "browser.log").read_bytes())
    if enabled:
        def listening():
            try:
                with socket.socket(socket.AF_UNIX) as probe:
                    probe.connect(str(socket_path))
                return True
            except OSError:
                return False
        eventually(listening)
    else:
        check("disabled server has no socket", not socket_path.exists())

def quit_browser():
    if process is not None and process.poll() is None:
        command("cra://debug?quit=1")
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            raise AssertionError("Browser did not quit cleanly")

class Client:
    def __init__(self):
        self.proc = subprocess.Popen([str(executable), "--mcp", str(socket_path)],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.next_id = 0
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
        assert select.select([self.proc.stdout], [], [], 125)[0], "MCP response timeout"
        line = self.proc.stdout.readline()
        if not line:
            raise EOFError("MCP connection closed")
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

def tabs(client):
    return value(client.tool("tabs_list"))

def evaluate(client, tab, expression):
    return client.tool("page_evaluate", {"tabId": tab, "expression": expression})

try:
    launch(False)
    # The bridge reads the saved Allow local agents setting (MCPAgentLaunch.afterConnectFailed), not this copy's
    # -mcpEnabled NO: saved off, it fails at once; saved on (the user's own Cra has agents on), it waits for this copy
    # to listen (up to 45 s). Either way nothing reaches stdout, where the agent reads MCP.
    saved_on = subprocess.run(["defaults", "read", bundle_id, "mcpEnabled"], capture_output=True, text=True).stdout.strip() == "1"
    try:
        unavailable = subprocess.run([str(executable), "--mcp", str(socket_path)], input=b"", capture_output=True, timeout=5)
        check("disabled bridge fails without stdout", not saved_on and unavailable.returncode != 0 and not unavailable.stdout, unavailable)
    except subprocess.TimeoutExpired as waiting:
        check("with agents saved on, the bridge waits for this Cra without writing stdout", saved_on and not waiting.stdout, waiting.stdout)
    quit_browser()
    launch(True)
    client = Client()
    check("36 tools advertised (history off)", len(client.call("tools/list")["result"]["tools"]) == 36)
    check("socket mode 0600", socket_path.stat().st_mode & 0o777 == 0o600)
    command("cra://open?url=" + quote(url + "/regression", safe=""))
    tab = eventually(lambda: next((t["id"] for t in tabs(client) if t["url"] == url + "/regression"), None))
    eventually(lambda: "/regression" in seen_paths)
    def read_page():
        result = client.tool("page_read", {"tabId": tab})
        if result["result"].get("isError"):
            return ""
        return value(result)["text"]
    eventually(lambda: "MCP integration" in read_page())
    check("read existing page", True)
    piped = [
      {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"eof","version":"1"}}},
      {"jsonrpc":"2.0","method":"notifications/initialized"},
      {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"page_read","arguments":{"tabId":tab}}}
    ]
    eof = subprocess.run([str(executable), "--mcp", str(socket_path)], input=b"".join(json.dumps(r).encode()+b"\n" for r in piped), capture_output=True, timeout=20)
    eof_responses = [json.loads(line) for line in eof.stdout.splitlines()]
    check("page read drains successfully after stdin EOF", any(r.get("id") == 2 and not r.get("result", {}).get("isError", True) for r in eof_responses))
    if options.pause_before_input:
        print("INPUT_READY " + str(folder / "start-input"), flush=True)
        eventually(lambda: (folder / "start-input").exists(), timeout=180)
    def input_tool(name, selector, **args):
        return client.tool(name, dict(tabId=tab, selector=selector, **args))
    # Activate through the public MCP tool after the optional human-ready pause.
    # macOS can occlude a just-launched window while the terminal regains focus.
    value(client.tool("tab_show", {"tabId": tab}))
    eventually(lambda: value(evaluate(client, tab, "document.visibilityState === 'visible' && document.hasFocus()"))["result"]["value"])
    # Paced like a person when asked (humanize); the checks below measure that pacing.
    result = value(input_tool("page_fill", "#name", text="Mäx 🦊", humanize=True))
    check("native fill confirms trusted input", result["trustedEvents"]["input"] >= 5)
    value(input_tool("page_press", "#name", key="End", humanize=True))
    value(input_tool("page_type", "#name", text="!", humanize=True))
    value(input_tool("page_click", "#go", humanize=True))
    result = value(evaluate(client, tab, "document.querySelector('#out').textContent"))
    check("native Unicode typing and click", result["result"]["value"] == "Mäx 🦊!")
    value(input_tool("page_fill", "#name", text="abcd", humanize=True))
    value(input_tool("page_press", "#name", key="Home", humanize=True))
    value(input_tool("page_press", "#name", key="ArrowRight", humanize=True))
    value(input_tool("page_type", "#name", text="X", humanize=True))
    check("typing preserves the established caret", value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"] == "aXbcd")
    events = value(evaluate(client, tab, "window.inputEvents"))["result"]["value"]
    check("fixture sees trusted mouse and keyboard", all(e["trusted"] for e in events) and {"mousedown", "mouseup", "click", "keydown", "keyup", "input"}.issubset({e["type"] for e in events}))
    downs = [e["time"] for e in events if e["type"] == "keydown"]
    gaps = [b-a for a,b in zip(downs,downs[1:])]
    check("typing has paced variable intervals", len(gaps) > 3 and min(gaps) >= 5 and max(gaps)-min(gaps) > 3)
    check("pointer follows multiple intermediate points", sum(e["type"] == "mousemove" for e in events) > 10)
    value(input_tool("page_fill", "#name", text="replacement"))
    check("native fill replaces existing content", value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"] == "replacement")
    value(input_tool("page_fill", "#name", text=""))
    check("empty fill clears field", value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"] == "")
    for selector, reason in [("#missing", "no_match"), ("button", "ambiguous_selector"),
                             ("#disabled", "disabled"), ("#covered", "covered"), ("#readonly", "read_only"),
                             ("#inert-field", "disabled"), ("#transparent-field", "not_visible")]:
        refusal = input_tool("page_fill", selector, text="must not arrive")["result"]
        outcome = refusal["structuredContent"]["input"]
        check("target reason for " + selector, refusal["isError"] and outcome["reason"] == reason
              and outcome["status"] == "not_dispatched" and not outcome["dispatchAttempted"], outcome)
        if selector == "button":
            count = value(evaluate(client, tab, "document.querySelectorAll('button').length"))["result"]["value"]
            check("ambiguous selector reports only tags", outcome["matchCount"] == count
                  and outcome["candidates"] == [{"tag": "button"}] * min(count, 5), outcome)
        elif selector == "#missing":
            check("missing selector has no candidates", outcome["matchCount"] == 0 and "candidates" not in outcome)
    check("refuses hidden target", input_tool("page_fill", "#hidden", text="must not arrive")["result"]["isError"])
    check("rejects unsupported key", "error" in input_tool("page_press", "#name", key="F999"))
    check("rejects oversized text", "error" in input_tool("page_type", "#name", text="x" * 20001))
    value(input_tool("page_fill", "#multiline", text="first\nsecond"))
    check("textarea preserves newline", value(evaluate(client, tab, "document.querySelector('#multiline').value"))["result"]["value"] == "first\nsecond")
    value(input_tool("page_fill", "#name", text="Submitted by newline\n"))
    check("a newline in a one-line field presses Enter", value(evaluate(client, tab, "document.querySelector('#out').textContent"))["result"]["value"] == "Submitted by newline")
    check("focus replacement aborts input", input_tool("page_fill", "#replace-on-focus", text="must not arrive")["result"]["isError"])
    check("replacement receives no text", value(evaluate(client, tab, "document.querySelector('#replace-on-focus').value"))["result"]["value"] == "")
    value(input_tool("page_fill", "#name", text="Enter submits"))
    value(input_tool("page_press", "#name", key="Enter"))
    check("native Enter submits form", value(evaluate(client, tab, "document.querySelector('#out').textContent"))["result"]["value"] == "Enter submits")
    snapshot = value(client.tool("page_snapshot", {"tabId": tab}))
    (folder / "snapshot.json").write_text(json.dumps(snapshot, indent=2))
    name_ref = next(e["ref"] for e in snapshot["elements"] if e["role"] == "textbox" and e["name"].casefold() == "your name")
    again = value(client.tool("page_snapshot", {"tabId": tab}))
    check("snapshot keeps stable refs", name_ref in [e.get("ref") for e in again["elements"]])
    check("snapshot omits value properties", all("value" not in e for e in snapshot["elements"]))
    value(input_tool("page_fill", "#name", text="snapshot-private-marker"))
    masked = value(client.tool("page_snapshot", {"tabId": tab}))
    check("snapshot omits textbox value descendants", "snapshot-private-marker" not in json.dumps(masked))
    value(client.tool("page_fill", {"tabId": tab, "ref": name_ref, "text": "a👨‍👩‍👧‍👦🇨🇭👍🏽b"}))
    check("ZWJ flags and skin tones roundtrip", value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"] == "a👨‍👩‍👧‍👦🇨🇭👍🏽b")
    value(input_tool("page_fill", "#name", text="abcd"))
    value(input_tool("page_click", "#go"))
    value(input_tool("page_type", "#name", text=" X"))
    check("unfocused typing appends predictably", value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"] == "abcd X")
    value(client.tool("page_press", {"tabId": tab, "key": "ArrowLeft", "modifiers": "Shift"}))
    value(input_tool("page_type", "#name", text="Y"))
    check("modifier key selection replaces selected text", value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"] == "abcd Y")
    before = value(evaluate(client, tab, "window.inputEvents.length"))["result"]["value"]
    rejected = input_tool("page_press", "h1", key="Escape")
    check("nonfocusable target refuses before any input", rejected["result"]["isError"] and value(evaluate(client, tab, "window.inputEvents.length"))["result"]["value"] == before)
    check("press on an unfocused button cannot submit", input_tool("page_press", "#go", key="Tab")["result"]["isError"])
    before_hover = value(evaluate(client, tab, "window.inputEvents.length"))["result"]["value"]
    value(input_tool("page_hover", "#go"))
    hover_events = value(evaluate(client, tab, "window.inputEvents.slice(" + str(before_hover) + ")"))["result"]["value"]
    check("hover reaches target without click", any(e["type"] == "mousemove" and e["trusted"] for e in hover_events) and not any(e["type"] in ("click", "mousedown", "mouseup") for e in hover_events))
    value(input_tool("page_click", "#check"))
    check("native checkbox toggles", value(evaluate(client, tab, "document.querySelector('#check').checked"))["result"]["value"] is True)
    value(input_tool("page_fill", "#rich", text="Plain notes 🦊"))
    check("plain contenteditable input", value(evaluate(client, tab, "document.querySelector('#rich').textContent"))["result"]["value"] == "Plain notes 🦊")
    value(input_tool("page_fill", "#rich", text="Replaced"))
    check("contenteditable replaces content", value(evaluate(client, tab, "document.querySelector('#rich').textContent"))["result"]["value"] == "Replaced")
    value(input_tool("page_fill", "#rich", text="a  b "))
    check("contenteditable preserves repeated and trailing spaces", value(evaluate(client, tab, "document.querySelector('#rich').textContent.replace(/\\u00a0/g,' ')"))["result"]["value"] == "a  b ")
    value(input_tool("page_select", "#choice", value="two"))
    check("native select chooses exact value", value(evaluate(client, tab, "document.querySelector('#choice').value"))["result"]["value"] == "two")
    for option in ("three", "one", "two", "two"):
        value(input_tool("page_select", "#choice", value=option))
        check("repeated native select reaches " + option, value(evaluate(client, tab, "document.querySelector('#choice').value"))["result"]["value"] == option)
    check("unknown select value refuses", input_tool("page_select", "#choice", value="absent")["result"]["isError"])
    value(evaluate(client, tab, "document.querySelector('#choice').insertAdjacentHTML('afterend','<select id=ambiguous-select><option value=band>Bandana</option><option value=banana>Banana</option></select>')"))
    selection_events = value(evaluate(client, tab, "window.inputEvents.length"))["result"]["value"]
    shared = value(input_tool("page_select", "#ambiguous-select", value="banana"))
    check("shared-start select types the unique prefix", value(evaluate(client, tab, "document.querySelector('#ambiguous-select').value"))["result"]["value"] == "banana")
    check("select reports no options passed when typing never changed it on the way", "note" not in shared)
    value(input_tool("page_select", "#choice", label="First"))
    check("select by visible label", value(evaluate(client, tab, "document.querySelector('#choice').value"))["result"]["value"] == "one")

    value(input_tool("page_scroll", "#scroll-box", dy=600))
    check("native wheel scrolls nested region", value(evaluate(client, tab, "document.querySelector('#scroll-box').scrollTop"))["result"]["value"] > 0)
    value(input_tool("page_click", "#delay-button"))
    value(client.tool("page_wait", {"tabId": tab, "text": "Ready to continue", "selector": "#delayed-status"}))
    check("wait observes asynchronous page change", True)
    check("wait timeout is a tool error", client.tool("page_wait", {"tabId": tab, "selector": "#absent", "timeoutMs": 100})["result"]["isError"])
    value(client.tool("page_wait", {"tabId": tab, "selector": "#absent", "state": "detached"}))
    check("wait supports detached target", True)
    shot = client.tool("page_screenshot", {"tabId": tab})["result"]
    image_data = base64.b64decode(shot["content"][0]["data"])
    (folder / "screenshot.jpg").write_bytes(image_data)
    shot_meta = json.loads(shot["content"][1]["text"])
    check("screenshot is an actual MCP JPEG", not shot["isError"] and shot["content"][0]["mimeType"] == "image/jpeg" and image_data[:3] == b"\xff\xd8\xff")
    image_info = subprocess.check_output(["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(folder / "screenshot.jpg")], text=True)
    dimensions = [int(line.split(":")[-1]) for line in image_info.splitlines() if "pixelWidth:" in line or "pixelHeight:" in line]
    check("Retina screenshot respects pixel budget", len(dimensions) == 2 and max(dimensions) <= 1280 and "x/y for page_click" in shot_meta["coordinates"])
    png_shot = client.tool("page_screenshot", {"tabId": tab, "format": "png"})["result"]
    png_data = base64.b64decode(png_shot["content"][0]["data"])
    png_w, png_h, _ = decode_png(png_data)
    check("inline PNG screenshot is valid PNG within budget", not png_shot["isError"] and png_shot["content"][0]["mimeType"] == "image/png" and png_data.startswith(b"\x89PNG\r\n\x1a\n") and max(png_w, png_h) <= 1280)
    vp_height = value(evaluate(client, tab, "document.documentElement.clientHeight"))["result"]["value"]
    vp_width = value(evaluate(client, tab, "document.documentElement.clientWidth"))["result"]["value"]
    full_png_shot = client.tool("page_screenshot", {"tabId": tab, "fullPage": True, "format": "png"})["result"]
    full_bytes = base64.b64decode(full_png_shot["content"][0]["data"])
    full_w, full_h, _ = decode_png(full_bytes)
    full_meta = json.loads(full_png_shot["content"][1]["text"])
    check("full-page PNG comes back inline, within budget and taller than the viewport",
          not full_png_shot["isError"] and full_png_shot["content"][0]["mimeType"] == "image/png"
          and (full_w, full_h) == (full_meta["width"], full_meta["height"]) and max(full_w, full_h) <= 1280
          and full_h / full_w > vp_height / vp_width,
          detail={"meta": full_meta, "vp": (vp_width, vp_height), "png_dims": (full_w, full_h)})
    check("screenshot export is refused (-32602), nothing is written to disk",
          client.tool("page_screenshot", {"tabId": tab, "fullPage": True, "export": True}).get("error", {}).get("code") == -32602
          and not any((profile / "mcp-exports").glob("*.png")) and not any((profile / "mcp-exports").glob("*.jpg")))
    # Coordinate contract: fullPage and element screenshots must never alter viewport x/y scale.
    value(evaluate(client, tab, "window.scrollTo(0, 0); document.querySelector('#name').value = 'coord-preserved'; true"))
    vp_shot = client.tool("page_screenshot", {"tabId": tab})["result"]
    vp_meta = json.loads(vp_shot["content"][1]["text"])
    go_rect = value(evaluate(client, tab, "(() => { const r = document.querySelector('#go').getBoundingClientRect(); return {x: r.left + r.width / 2, y: r.top + r.height / 2, vw: document.documentElement.clientWidth, vh: document.documentElement.clientHeight}; })()"))["result"]["value"]
    click_x = go_rect["x"] * vp_meta["width"] / go_rect["vw"]
    click_y = go_rect["y"] * vp_meta["height"] / go_rect["vh"]
    full_inline = client.tool("page_screenshot", {"tabId": tab, "fullPage": True})["result"]
    full_inline_meta = json.loads(full_inline["content"][1]["text"])
    check("inline fullPage screenshot warns not for x/y input", not full_inline["isError"] and "Not for x/y input" in full_inline_meta["coordinates"])
    elem_inline = client.tool("page_screenshot", {"tabId": tab, "selector": "#go"})["result"]
    elem_inline_meta = json.loads(elem_inline["content"][1]["text"])
    check("inline element screenshot warns not for x/y input", not elem_inline["isError"] and "Not for x/y input" in elem_inline_meta["coordinates"])
    value(evaluate(client, tab, "window.scrollTo(0, 0); true"))
    value(client.tool("page_click", {"tabId": tab, "x": click_x, "y": click_y}))
    check("viewport x/y click still hits after fullPage and element screenshots", value(evaluate(client, tab, "document.querySelector('#out').textContent"))["result"]["value"] == "coord-preserved")
    # Scrolled-page element screenshot pixel verification: proves DOM.getBoxModel scroll offset is exact.
    scrolled_tab = value(client.tool("tab_open", {"url": url + "/screenshot-scrolled", "windowless": True}))["tabId"]
    eventually(lambda: any(t["id"] == scrolled_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": scrolled_tab, "url": url + "/screenshot-scrolled"}))
    value(evaluate(client, scrolled_tab, "window.scrollTo(0, 600); true"))
    eventually(lambda: value(evaluate(client, scrolled_tab, "window.scrollY"))["result"]["value"] >= 500)
    red_shot = client.tool("page_screenshot", {"tabId": scrolled_tab, "selector": "#red-box", "format": "png"})["result"]
    red_scroll_y = value(evaluate(client, scrolled_tab, "window.scrollY"))["result"]["value"]
    red_w, red_h, red_px = decode_png(base64.b64decode(red_shot["content"][0]["data"]))
    center_rgb = red_px(red_w // 2, red_h // 2)
    sample_rgbs = [red_px(red_w // 4, red_h // 4), center_rgb, red_px(red_w * 3 // 4, red_h * 3 // 4)]
    expected_red_w, expected_red_h = 200, 120
    check("scrolled element screenshot captures exact red box pixels and size",
          red_scroll_y >= 500 and not red_shot["isError"]
          and abs(red_w - expected_red_w) <= 2 and abs(red_h - expected_red_h) <= 2
          and all(r > 200 and g < 30 and b < 30 for r, g, b in sample_rgbs),
          detail={"scrollY": red_scroll_y, "dims": (red_w, red_h), "expected": (expected_red_w, expected_red_h), "sample_rgbs": sample_rgbs})
    check("display:none element screenshot returns tool error", client.tool("page_screenshot", {"tabId": scrolled_tab, "selector": "#hidden-box"})["result"]["isError"])
    check("zero-size element screenshot returns tool error", client.tool("page_screenshot", {"tabId": scrolled_tab, "selector": "#zero-box"})["result"]["isError"])
    check("multi-match selector screenshot returns tool error", client.tool("page_screenshot", {"tabId": scrolled_tab, "selector": ".dup"})["result"]["isError"])
    value(client.tool("tab_close", {"tabId": scrolled_tab}))
    # Negative validation cases rejected at JSON-RPC parameter level (-32602).
    check("fullPage with selector rejected (-32602)", client.tool("page_screenshot", {"tabId": tab, "fullPage": True, "selector": "#go"}).get("error", {}).get("code") == -32602)
    check("fullPage with ref rejected (-32602)", client.tool("page_screenshot", {"tabId": tab, "fullPage": True, "ref": name_ref}).get("error", {}).get("code") == -32602)
    check("ref with selector rejected (-32602)", client.tool("page_screenshot", {"tabId": tab, "ref": name_ref, "selector": "#go"}).get("error", {}).get("code") == -32602)
    check("invalid screenshot format rejected (-32602)", client.tool("page_screenshot", {"tabId": tab, "format": "webp"}).get("error", {}).get("code") == -32602)
    check("invalid nativeResolution rejected (-32602)", client.tool("page_screenshot", {"tabId": tab, "nativeResolution": "yes"}).get("error", {}).get("code") == -32602)
    pdf = value(client.tool("page_pdf", {"tabId": tab}))
    pdf_path = Path(pdf["path"])
    check("PDF export is private and valid", pdf_path.read_bytes().startswith(b"%PDF-") and pdf_path.stat().st_mode & 0o777 == 0o600 and pdf_path.parent.resolve() == (profile / "mcp-exports").resolve())
    # Set up a replacement deliberately; a previously retained ref must never follow it.
    value(evaluate(client, tab, "document.querySelector('#name').replaceWith(document.querySelector('#name').cloneNode(true)); true"))
    check("detached ref cannot retarget replacement", client.tool("page_click", {"tabId": tab, "ref": name_ref})["result"]["isError"])
    check("stale ref screenshot returns tool error", client.tool("page_screenshot", {"tabId": tab, "ref": name_ref})["result"]["isError"])
    # #1158 (locked by MCPScreenshotTests.theViewportCaptureNeverAsksForTheDevicePixelRatio)
    # A WebKit tab answers the layout metrics and the capture, not the frame tree that reading devicePixelRatio
    # needs; #1158 read it for every capture, so a plain page_screenshot of a DRM site came back as an error.
    webkit_tab = value(client.tool("tab_open", {"url": url.replace("127.0.0.1", "localhost") + "/webkit"}))["tabId"]
    eventually(lambda: any(t["id"] == webkit_tab and t["loaded"] for t in tabs(client)))
    webkit_shot = client.tool("page_screenshot", {"tabId": webkit_tab})["result"]
    print("WebKit screenshot: " + (webkit_shot["content"][0].get("text", "image") if webkit_shot["isError"] else "image"), flush=True)
    check("a WebKit tab's viewport screenshot is a JPEG", not webkit_shot["isError"] and base64.b64decode(webkit_shot["content"][0]["data"])[:3] == b"\xff\xd8\xff")
    webkit_native_shot = client.tool("page_screenshot", {"tabId": webkit_tab, "nativeResolution": True, "format": "jpeg"})["result"]
    print("WebKit native screenshot: " + (webkit_native_shot["content"][0].get("text", "image") if webkit_native_shot["isError"] else "image"), flush=True)
    check("a WebKit tab's native viewport screenshot succeeds without frame tree",
          not webkit_native_shot["isError"] and webkit_native_shot["content"][0]["mimeType"] == "image/jpeg"
          and base64.b64decode(webkit_native_shot["content"][0]["data"])[:3] == b"\xff\xd8\xff",
          detail=webkit_native_shot.get("content", [{}])[0].get("text"))
    before_webkit_tabs = len(tabs(client))
    wk_open = client.tool("tab_open", {"url": url.replace("127.0.0.1", "localhost") + "/webkit-cap", "captureNetwork": True})["result"]
    wk_nav = client.tool("page_navigate", {"tabId": webkit_tab, "url": url.replace("127.0.0.1", "localhost") + "/webkit-nav", "captureNetwork": True})["result"]
    wk_net = client.tool("page_network", {"tabId": webkit_tab})["result"]
    check("WebKit refuses captureNetwork on tab_open, page_navigate and page_network without creating a tab",
          wk_open["isError"] and "Safari's engine" in wk_open["content"][0]["text"]
          and len(tabs(client)) == before_webkit_tabs
          and wk_nav["isError"] and "Safari's engine" in wk_nav["content"][0]["text"]
          and wk_net["isError"] and "Safari's engine" in wk_net["content"][0]["text"],
          {"open": wk_open, "nav": wk_nav, "net": wk_net})
    value(client.tool("tab_close", {"tabId": webkit_tab}))
    ch_tab = value(client.tool("tab_open", {"url": url + "/next?wk-nav-check=1"}))["tabId"]
    value(client.tool("page_wait", {"tabId": ch_tab, "url": url + "/next?wk-nav-check=1"}))
    ch_wk_nav = client.tool("page_navigate", {"tabId": ch_tab, "url": url.replace("127.0.0.1", "localhost") + "/webkit-from-chromium", "captureNetwork": True})["result"]
    ch_wk_net = client.tool("page_network", {"tabId": ch_tab, "id": 1})["result"]
    ch_tab_row = next((t for t in tabs(client) if t["id"] == ch_tab), {})
    check("Chromium page_navigate(captureNetwork=true) to WebKit destination refuses without navigating or enabling capture",
          ch_wk_nav["isError"] and "Safari's engine" in ch_wk_nav["content"][0]["text"]
          and ch_tab_row.get("url", "").endswith("/next?wk-nav-check=1")
          and ch_wk_net["isError"] and "hasn't started" in ch_wk_net["content"][0]["text"],
          {"nav": ch_wk_nav, "tab": ch_tab_row, "net": ch_wk_net})
    value(client.tool("tab_close", {"tabId": ch_tab}))
    # tab_open opens like a ⌘-clicked link: in the sidebar, loading, not selected.
    agent_tab = value(client.tool("tab_open", {"url": url + "/next?agent=1"}))["tabId"]
    eventually(lambda: any(t["id"] == agent_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": agent_tab, "url": url + "/next?agent=1"}))
    check("agent tab opens in existing session", value(evaluate(client, agent_tab, "document.cookie.includes('mcp_fixture=session')"))["result"]["value"] is True)
    listed = next(t for t in tabs(client) if t["id"] == agent_tab)
    check("opened tab stays in the background", not listed.get("selected") and not listed.get("active") and listed["section"] == "today")
    check("the user's tab stays on screen", next(t for t in tabs(client) if t["id"] == tab).get("active") is True)
    search = value(client.tool("tabs_search", {"query": "agent 1", "space": listed["space"], "section": "today"}))
    check("tabs_search finds a tab by URL with space and section filters", search["count"] == 1 and search["tabs"][0]["id"] == agent_tab)
    check("tab_open has no source page", "openerTabId" not in listed)
    value(client.tool("tab_show", {"tabId": agent_tab}))
    value(client.tool("page_wait", {"tabId": agent_tab, "selector": "#next"}))
    value(evaluate(client, agent_tab, "Object.assign(document.querySelector('#next'), {target:'_blank', href:'/link-child'}); true"))
    value(client.tool("page_click", {"tabId": agent_tab, "selector": "#next"}))
    child = eventually(lambda: next((t for t in tabs(client) if t["url"] == url + "/link-child"), None))
    check("a new link tab names its live source", child.get("openerTabId") == agent_tab, child)
    # Today tabs close from any connection, like ⌘W.
    foreign = Client()
    value(foreign.tool("tab_close", {"tabId": agent_tab}))
    foreign.close()
    check("a today tab closes", agent_tab not in [t["id"] for t in tabs(client)])
    remaining = next(t for t in tabs(client) if t["id"] == child["id"])
    check("a closed source is omitted", "openerTabId" not in remaining, remaining)
    value(client.tool("tab_close", {"tabId": child["id"]}))
    value(client.tool("tab_show", {"tabId": tab}))
    check("tab show restores existing tab", True)
    # Cancellation and ping share the same connection while the input operation is running.
    seen_paths.clear()
    client.next_id += 1
    fill_id = client.next_id
    client.proc.stdin.write(json.dumps({"jsonrpc":"2.0", "id":fill_id, "method":"tools/call", "params":{"name":"page_fill", "arguments":{"tabId":tab,"selector":"#name","text":"c"*90,"humanize":True}}}).encode() + b"\n")
    client.proc.stdin.flush()
    eventually(lambda: "/input-progress?length=3" in seen_paths)
    started = time.monotonic()
    check("ping is responsive during input", client.call("ping")["result"] == {} and time.monotonic() - started < 1)
    client.proc.stdin.write(json.dumps({"jsonrpc":"2.0", "method":"notifications/cancelled", "params":{"requestId":fill_id}}).encode() + b"\n")
    client.proc.stdin.flush()
    assert select.select([client.proc.stdout], [], [], 10)[0]
    cancelled = json.loads(client.proc.stdout.readline())
    check("MCP cancellation returns partial-action error", cancelled["id"] == fill_id and cancelled["result"]["isError"])
    check("cancelled typing may have reached the page", cancelled["result"]["structuredContent"]["input"] ==
          {"status": "unknown", "dispatchAttempted": True, "code": "input_failed"})
    check("connection survives cancellation", client.call("ping")["result"] == {})
    check("MCP cancellation stops remaining input", 0 < len(value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"]) < 90)
    # A connection closing mid-gesture must stop typing and release the per-tab lease.
    owner = Client()
    seen_paths.clear()
    owner.next_id += 1
    owner.proc.stdin.write(json.dumps({"jsonrpc":"2.0", "id":owner.next_id, "method":"tools/call", "params":{"name":"page_fill", "arguments":{"tabId":tab, "selector":"#name", "text":"z"*90, "humanize":True}}}).encode() + b"\n")
    owner.proc.stdin.flush()
    eventually(lambda: "/input-progress?length=3" in seen_paths)
    check("input is already underway before cancellation", client.tool("page_read", {"tabId":tab})["result"].get("isError"))
    check("concurrent navigation cannot interrupt input", client.tool("page_navigate", {"tabId":tab,"url":url+"/must-not-open"})["result"]["isError"])
    owner.proc.terminate()
    owner.proc.wait(timeout=5)
    eventually(lambda: not client.tool("page_read", {"tabId":tab})["result"].get("isError"))
    check("disconnect cancels remaining typing", 0 < len(value(evaluate(client, tab, "document.querySelector('#name').value"))["result"]["value"]) < 90)
    value(input_tool("page_fill", "#name", text="after disconnect"))
    check("input works after cancelled owner", True)
    value(input_tool("page_click", "#next"))
    eventually(lambda: "/next" in seen_paths)
    check("native link click navigates", True)
    result = value(evaluate(client, tab, "Promise.resolve(document.cookie.includes('mcp_fixture=session'))"))
    check("promise and existing session", result["result"]["value"] is True)
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/next"}))
    eventually(lambda: "/next" in seen_paths)
    eventually(lambda: value(evaluate(client, tab, "location.pathname"))["result"]["value"] == "/next")
    check("HTTP navigation completes", True)
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/slow-navigation"}))
    value(client.tool("page_wait", {"tabId": tab}))
    check("wait after navigation cannot match old document", value(evaluate(client, tab, "location.pathname"))["result"]["value"] == "/slow-navigation")
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/next"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/next"}))
    check("old document refs are rejected", client.tool("page_click", {"tabId": tab, "ref": name_ref})["result"]["isError"])
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/history-second"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/history-second"}))
    value(client.tool("page_history", {"tabId": tab, "action": "back"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/next"}))
    value(client.tool("page_history", {"tabId": tab, "action": "forward"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/history-second"}))
    value(client.tool("page_history", {"tabId": tab, "action": "reload"}))
    value(client.tool("page_wait", {"tabId": tab, "text": "MCP integration"}))
    check("history back forward and reload", True)
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/#same"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/#same"}))
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/#same"}))
    check("same-fragment no-op navigation has bounded wait", client.tool("page_wait", {"tabId": tab, "timeoutMs": 100})["result"]["isError"])
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/#same"}))
    check("wait recovers after navigation never commits", True)
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/#different"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/#different"}))
    check("same-document fragment navigation is observed", value(client.tool("page_read", {"tabId": tab}))["url"] == url + "/#different")
    value(evaluate(client, tab, "document.body.insertAdjacentHTML('beforeend','<svg><a href=/svg-link><text>SVG link</text></a></svg>')"))
    check("page read tolerates SVG links", "MCP integration" in value(client.tool("page_read", {"tabId": tab}))["text"])

    value(evaluate(client, tab, "document.body.innerText='漢'.repeat(150000); true"))
    offset = 0
    recovered_text = ""
    while True:
        part = value(client.tool("page_read", {"tabId": tab, "offset": offset}))
        recovered_text += part["text"]
        if part["nextOffset"] is None: break
        offset = part["nextOffset"]
    check("large CJK page reads without truncation", recovered_text == "漢" * 150000)
    value(evaluate(client, tab, "document.body.innerHTML='<a href=\"/\">'+ 'x'.repeat(149)+'🦊</a>'; true"))
    cut = value(client.tool("page_read", {"tabId": tab, "offset": 150}))
    check("read never splits surrogate pairs", cut["text"] == "" and cut["links"][0]["text"] == "x" * 149)
    value(evaluate(client, tab, "JSON.stringify=()=> 'spoofed'; true"))
    check("page read ignores page-world JSON overrides", value(client.tool("page_read", {"tabId": tab}))["url"] == url + "/#different")
    value(client.tool("page_history", {"tabId": tab, "action": "reload"}))
    value(client.tool("page_wait", {"tabId": tab, "text": "MCP integration"}))
    # Scoped page_read with selector: container text/links, root link, emoji pagination, 50-link cap, and strict refusals.
    read_tab = value(client.tool("tab_open", {"url": url + "/read-selector"}))["tabId"]
    eventually(lambda: any(t["id"] == read_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": read_tab, "url": url + "/read-selector"}))
    default_read = value(client.tool("page_read", {"tabId": read_tab}))
    check("default page_read without selector keeps whole-document behavior",
          "Scoped Article" in default_read["text"] and "SIBLING_ONLY_TEXT" in default_read["text"]
          and set(default_read) == {"title", "url", "text", "nextOffset", "links", "contentTrust"})
    scoped = value(client.tool("page_read", {"tabId": read_tab, "selector": "#target-article"}))
    scoped_json = json.dumps(scoped)
    check("scoped page_read returns only container text and visible links without siblings or hidden content",
          set(scoped) == {"title", "url", "text", "nextOffset", "links", "contentTrust"}
          and scoped["contentTrust"] == "untrusted"
          and "Scoped Article" in scoped["text"]
          and "Visible paragraph text." in scoped["text"]
          and "Summary Visible" in scoped["text"]
          and "SIBLING_ONLY_TEXT" not in scoped_json
          and "/sibling-link" not in scoped_json
          and "SECRET_" not in scoped_json
          and "HIDDEN_SPAN" not in scoped_json
          and scoped["links"] == [{"text": "Visible Link", "url": url + "/clean-link"}],
          scoped)
    root_link = value(client.tool("page_read", {"tabId": read_tab, "selector": "#root-link"}))
    check("scoped page_read includes root anchor element in links",
          root_link["text"] == "Root Link Label"
          and root_link["links"] == [{"text": "Root Link Label", "url": url + "/root-dest"}],
          root_link)
    many = value(client.tool("page_read", {"tabId": read_tab, "selector": "#many-links"}))
    check("scoped page_read skips hidden links and caps visible links at 50 with safe truncation",
          len(many["links"]) == 50
          and many["links"][0] == {"text": "x" * 149, "url": url + "/item-0"}
          and many["links"][-1] == {"text": "Item 49", "url": url + "/item-49"}
          and all("/hidden-before" not in link["url"] for link in many["links"]),
          {"count": len(many["links"]), "first": many["links"][0], "last": many["links"][-1]})
    p1 = value(client.tool("page_read", {"tabId": read_tab, "selector": "#emoji-long"}))
    p2 = value(client.tool("page_read", {"tabId": read_tab, "selector": "#emoji-long", "offset": p1["nextOffset"]}))
    mid = value(client.tool("page_read", {"tabId": read_tab, "selector": "#emoji-long", "offset": 20000}))
    check("scoped page_read paginates UTF-16 emoji boundary without splitting surrogates or leaking siblings",
          p1["text"] == "a" * 19999 and p1["nextOffset"] == 19999
          and p2["text"] == "🦊" + "b" * 500 and p2["nextOffset"] is None
          and mid["text"] == "b" * 500 and mid["nextOffset"] is None
          and "SIBLING_ONLY_TEXT" not in p1["text"] and "SIBLING_ONLY_TEXT" not in p2["text"],
          {"p1_len": len(p1["text"]), "p1_next": p1["nextOffset"], "p2_prefix": p2["text"][:5], "mid_prefix": mid["text"][:5]})
    for bad_sel in [
        "[invalid", "   ", "#does-not-exist", ".dup-section",
        "#svg-box", "#svg-anchor", "head", "script", "#empty-canvas", "#empty-frame",
        "#root-display-none", "#root-ancestor-hidden", "#root-attr-hidden", "#root-until-found",
        "#root-cv-hidden", "#root-display-contents", "#root-vis-hidden", "#root-opacity-zero",
        "#root-closed-details", "#root-unslotted",
        "#secret-password", "#secret-input", "#secret-textarea", "#secret-select",
        "#secret-ce", "#secret-ce-child", "#secret-ce-false",
        "#container-with-input", "#container-with-textarea", "#container-with-select",
        "#container-with-ce", "#container-with-shadow-input",
    ]:
        bad_resp = client.tool("page_read", {"tabId": read_tab, "selector": bad_sel})
        bad_text = json.dumps(bad_resp)
        check("scoped page_read refuses " + bad_sel,
              bad_resp.get("result", {}).get("isError") is True
              and "SECRET_" not in bad_text
              and "SIBLING_ONLY_TEXT" not in bad_text
              and "Scoped Article" not in bad_text,
              bad_resp)
    check("page_read rejects ref combined with selector (-32602)",
          client.tool("page_read", {"tabId": read_tab, "ref": "e-1", "selector": "#target-article"}).get("error", {}).get("code") == -32602)
    check("page_read rejects empty selector (-32602)",
          client.tool("page_read", {"tabId": read_tab, "selector": ""}).get("error", {}).get("code") == -32602)
    batch_scoped = client.tool("page_batch", {"tabId": read_tab, "steps": [{"tool": "page_read", "arguments": {"selector": "#root-link"}}]})["result"]
    check("page_batch supports scoped page_read",
          not batch_scoped["isError"] and "Root Link Label" in batch_scoped["content"][0]["text"]
          and "SIBLING_ONLY_TEXT" not in batch_scoped["content"][0]["text"],
          batch_scoped)
    batch_conflict = client.tool("page_batch", {"tabId": read_tab, "steps": [{"tool": "page_read", "arguments": {"ref": "e-1", "selector": "#root-link"}}]})["result"]
    check("page_batch refuses page_read with both ref and selector",
          batch_conflict["isError"] and "Give one target" in batch_conflict["content"][0]["text"],
          batch_conflict)
    cli_env = dict(os.environ, CRA_DATA_DIR=str(profile))
    cli_scoped = subprocess.run([str(executable), "--cli", "--json", "page_read", f"tabId={read_tab}", "selector=#root-link"],
                                env=cli_env, capture_output=True, text=True, timeout=20)
    cli_payload = json.loads(cli_scoped.stdout) if cli_scoped.stdout.strip() else {}
    check("CLI page_read works with selector",
          cli_scoped.returncode == 0 and cli_payload.get("ok") is True
          and cli_payload.get("result", {}).get("text") == "Root Link Label"
          and cli_payload.get("result", {}).get("links") == [{"text": "Root Link Label", "url": url + "/root-dest"}],
          {"rc": cli_scoped.returncode, "out": cli_scoped.stdout, "err": cli_scoped.stderr})
    value(client.tool("tab_close", {"tabId": read_tab}))
    # Presence-only download observation on regular tabs (isolated CRA_TEST_DOWNLOADS_DIR, never ~/Downloads).
    forbidden_download_keys = {"downloadId", "filename", "suggestedName", "path", "size", "bytes", "receivedBytes", "totalBytes"}
    def observed_download_only(reply, filename):
        ch = reply.get("changes")
        if not isinstance(ch, dict) or ch.get("observedDownload") is not True:
            return False
        if forbidden_download_keys & set(ch):
            return False
        text = json.dumps(ch)
        return filename not in text and str(downloads_dir) not in text

    dl_tab = value(client.tool("tab_open", {"url": url + "/download-observe"}))["tabId"]
    eventually(lambda: any(t["id"] == dl_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": dl_tab, "url": url + "/download-observe"}))
    dl_once = value(client.tool("page_click", {"tabId": dl_tab, "selector": "#dl-once"}))
    eventually(lambda: (downloads_dir / "observed-once.txt").exists())
    check("regular tab page_click reports presence-only observedDownload once in isolated folder",
          observed_download_only(dl_once, "observed-once.txt")
          and download_hits.get("/download/observed-once.txt") == 1,
          {"reply": dl_once, "hits": dict(download_hits)})
    slow_download_started.clear()
    slow_download_release.clear()
    slow_download_finished.clear()
    dl_slow = value(client.tool("page_click", {"tabId": dl_tab, "selector": "#dl-slow"}))
    check("in-progress download is observed on its first report",
          observed_download_only(dl_slow, "observed-slow.txt")
          and slow_download_started.is_set()
          and download_hits.get("/download/observed-slow.txt") == 1,
          {"reply": dl_slow, "hits": dict(download_hits)})
    # #release-slow triggers /download/release-slow inside this click's changes window so the old download finishes in-window.
    dl_after_slow = value(client.tool("page_click", {"tabId": dl_tab, "selector": "#release-slow"}))
    eventually(lambda: (downloads_dir / "observed-slow.txt").exists() and (downloads_dir / "observed-slow.txt").stat().st_size == 8192)
    check("old download progress and completion do not repeat observedDownload",
          slow_download_finished.is_set() and "observedDownload" not in json.dumps(dl_after_slow),
          dl_after_slow)
    # Deterministic unrelated-tab isolation: keep other_tab's changes window open while dl_tab downloads.
    other_dl_tab = value(client.tool("tab_open", {"url": url + "/download-observe"}))["tabId"]
    eventually(lambda: any(t["id"] == other_dl_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": other_dl_tab, "url": url + "/download-observe"}))
    other_tab_in_window.clear()
    other_tab_release.clear()
    other_reply = {}
    other_client = Client()
    def click_other():
        other_reply["value"] = value(other_client.tool("page_click", {"tabId": other_dl_tab, "selector": "#wait-other"}))
    other_thread = threading.Thread(target=click_other, daemon=True)
    other_thread.start()
    assert other_tab_in_window.wait(timeout=10), "other tab click never entered changes window"
    try:
        dl_from_first = value(client.tool("page_click", {"tabId": dl_tab, "selector": "#dl-other"}))
        eventually(lambda: (downloads_dir / "observed-other.txt").exists())
    finally:
        other_tab_release.set()
    other_thread.join(timeout=10)
    other_client.close()
    check("download in another tab does not trigger observedDownload on an unrelated tab",
          observed_download_only(dl_from_first, "observed-other.txt")
          and "value" in other_reply
          and "observedDownload" not in json.dumps(other_reply["value"])
          and download_hits.get("/download/observed-other.txt") == 1,
          {"dl_tab": dl_from_first, "other_tab": other_reply.get("value")})
    value(client.tool("tab_close", {"tabId": other_dl_tab}))
    dl_quiet = value(client.tool("page_click", {"tabId": dl_tab, "selector": "#dl-quiet", "changes": False}))
    eventually(lambda: (downloads_dir / "observed-quiet.txt").exists())
    check("changes=false omits observedDownload",
          "changes" not in dl_quiet and "observedDownload" not in json.dumps(dl_quiet)
          and download_hits.get("/download/observed-quiet.txt") == 1,
          dl_quiet)
    batch_dl = client.tool("page_batch", {"tabId": dl_tab, "steps": [
        {"tool": "page_click", "arguments": {"selector": "#dl-batch"}},
        {"tool": "page_click", "arguments": {"selector": "#noop"}},
    ]})["result"]
    eventually(lambda: (downloads_dir / "observed-batch.txt").exists())
    batch_step1 = json.loads(batch_dl["content"][0]["text"].split(": ", 1)[1])
    batch_step2 = json.loads(batch_dl["content"][1]["text"].split(": ", 1)[1])
    check("page_batch reports observedDownload only on the step that triggered it",
          not batch_dl["isError"]
          and observed_download_only(batch_step1, "observed-batch.txt")
          and "observedDownload" not in json.dumps(batch_step2)
          and download_hits.get("/download/observed-batch.txt") == 1,
          {"step1": batch_step1, "step2": batch_step2})
    cli_dl = subprocess.run([str(executable), "--cli", "--json", "page_click", f"tabId={dl_tab}", "selector=#dl-cli"],
                            env=cli_env, capture_output=True, text=True, timeout=20)
    cli_dl_payload = json.loads(cli_dl.stdout) if cli_dl.stdout.strip() else {}
    eventually(lambda: (downloads_dir / "observed-cli.txt").exists())
    check("CLI page_click reports observedDownload",
          cli_dl.returncode == 0 and cli_dl_payload.get("ok") is True
          and observed_download_only(cli_dl_payload.get("result", {}), "observed-cli.txt")
          and download_hits.get("/download/observed-cli.txt") == 1,
          {"rc": cli_dl.returncode, "out": cli_dl.stdout, "err": cli_dl.stderr})
    hidden_dl_tab = value(client.tool("tab_open", {"url": url + "/download-observe", "windowless": True}))["tabId"]
    value(client.tool("page_wait", {"tabId": hidden_dl_tab, "url": url + "/download-observe"}))
    hidden_click = value(client.tool("page_click", {"tabId": hidden_dl_tab, "selector": "#dl-hidden"}))
    hidden_transfer = value(client.tool("page_download", {"tabId": hidden_dl_tab, "url": url + "/download/sample.txt"}))
    check("windowless tab click and page_download never report observedDownload",
          "observedDownload" not in json.dumps(hidden_click)
          and "changes" not in hidden_transfer and "observedDownload" not in json.dumps(hidden_transfer)
          and not (downloads_dir / "observed-hidden.txt").exists(),
          {"click": hidden_click, "transfer": hidden_transfer})
    value(client.tool("tab_close", {"tabId": hidden_dl_tab}))
    value(client.tool("tab_close", {"tabId": dl_tab}))
    check("large result returns an explicit error", evaluate(client, tab, "'🦊'.repeat(100000)")["result"]["isError"])
    check("JS exception is a tool error", evaluate(client, tab, "throw new Error('fixture')")["result"]["isError"])
    check("forbidden navigation", client.tool("page_navigate", {"tabId": tab, "url": "file:///etc/passwd"})["result"]["isError"])
    check("invalid tool arguments", "error" in client.tool("page_read", {"tabId": 42}))
    raw = socket.socket(socket.AF_UNIX)
    raw.settimeout(5)
    raw.connect(str(socket_path))
    # A message over 1 MB is answered with why (its id when it shows) and skipped; the connection goes on, so one
    # oversized call doesn't take Cra's tools away from the agent (MCPLines).
    raw.sendall(b'{"jsonrpc":"2.0","id":"big","method":"tools/call","params":{"name":"page_read","arguments":{"tabId":"'
                + b"x" * (1_048_576 + 1) + b'"}}}\n')
    replies = raw.makefile("rb")
    said = json.loads(replies.readline())
    check("oversized frame is answered with why and its id", said.get("id") == "big" and said["error"]["code"] == -32600 and "over 1 MB" in said["error"]["message"], said)
    raw.sendall(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "oversize", "version": "1"}}}).encode() + b"\n")
    check("the connection goes on after an oversized frame", json.loads(replies.readline()).get("id") == 1)
    replies.close()  # the file holds the socket open too
    raw.close()
    other = Client()
    check("concurrent client works", other.call("ping")["result"] == {})
    other.close()
    peers = [Client() for _ in range(31)]
    excess = subprocess.run([str(executable), "--mcp", str(socket_path)],
                            input=b'{"jsonrpc":"2.0","id":1,"method":"ping"}\n',
                            capture_output=True, timeout=5)
    check("33rd client is refused", excess.returncode != 0 and json.loads(excess.stdout).get("error", {}).get("code") == -32001)
    for peer in peers:
        peer.close()
    check("existing client survives capacity limit", client.call("ping")["result"] == {})
    for _ in range(10):
        transient = Client()
        transient.close()
    check("repeated disconnects release client slots", client.call("ping")["result"] == {})
    slow = Client()
    started = time.monotonic()
    try:
        answer = evaluate(slow, tab, "new Promise(() => {})")
        timeout_observed = answer.get("result", {}).get("isError", False)
    except EOFError:
        timeout_observed = True
    check("unresolved page promise is bounded", timeout_observed and time.monotonic() - started < 28)
    check("other client survives page timeout", client.call("ping")["result"] == {})
    slow.close()
    client.close()
    client = Client()
    check("new client after timeout", client.call("ping")["result"] == {})
    process.kill()
    process.wait(timeout=10)
    eventually(lambda: client.proc.poll() is not None)
    check("browser crash disconnects client", True)
    launch(True)
    client = Client()
    check("restart recovers stale socket", client.call("ping")["result"] == {})
    client.close()
    quit_browser()
    check("clean shutdown removes socket", not socket_path.exists())
    launch(False)
    check("restart disabled stays unreachable", not socket_path.exists())
    quit_browser()
    (folder / "results.json").write_text(json.dumps(checks, indent=2))
    print("RESULTS " + str(folder / "results.json"), flush=True)
    if options.hold:
        launch(True)
        client = Client()
        existing = next((t for t in tabs(client) if t["url"].startswith(url + "/")), None)
        if existing:
            value(client.tool("page_navigate", {"tabId": existing["id"], "url": url + "/"}))
        else:
            command("cra://open?url=" + quote(url + "/", safe=""))
        eventually(lambda: any(t["url"] == url + "/" for t in tabs(client)))
        client.close()
        config = folder / "mcp.json"
        config.write_text(json.dumps({"mcpServers": {"cra": {"command": str(executable), "args": ["--mcp", str(socket_path)]}}}, indent=2))
        print("CLIENT_CONFIG " + str(config), flush=True)
        print("HOLDING for a real MCP client; Ctrl-C cleans up", flush=True)
        try:
            threading.Event().wait()
        except KeyboardInterrupt:
            print("Stopping isolated fixture", flush=True)
except Exception:
    print("DIAGNOSTICS " + str(folder), flush=True)
    try:
        diagnostic = Client()
        (folder / "input-events.json").write_text(json.dumps(evaluate(diagnostic, tab, "({events:window.inputEvents,visibility:document.visibilityState,focus:document.hasFocus()})"), indent=2))
        diagnostic.close()
    except Exception:
        pass
    raise
finally:
    slow_download_release.set()
    other_tab_release.set()
    for client in clients:
        if client.proc.poll() is None:
            client.proc.terminate()
            client.proc.wait(timeout=5)
    quit_browser()
    http.shutdown()
    log.close()
