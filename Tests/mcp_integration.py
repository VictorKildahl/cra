#!/usr/bin/env python3
"""Real-app MCP regression suite. Uses only a temporary profile and local HTTP fixture."""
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
batch_step_started = threading.Event()
batch_step_release = threading.Event()
batch_wake_armed = threading.Event()
batch_wake_started = threading.Event()
batch_wake_release = threading.Event()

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
        if self.path == "/no-content":
            self.send_response(204)
            self.end_headers()
            return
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
        if self.path == "/screenshot-visible-beyond":
            page = (
                '<!doctype html><meta charset="utf-8"><title>Visible beyond screenshot fixture</title>'
                '<style>html,body{margin:0;padding:0;background:#111111}'
                '#canvas{width:100%;background:#2266CC}#fill{width:100%;height:1400px;background:#2266CC}'
                '#tall{width:240px;height:1400px;background:#2266CC}</style>'
                '<div id="canvas"><button id="vis-btn" onclick="window.visClicks=(window.visClicks||0)+1" '
                'style="position:absolute;left:40px;top:40px;width:120px;height:40px">Click</button>'
                '<div id="fill"></div><div id="tall"></div></div>'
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
        if self.path == "/read-links":
            leading_noise = (
                ''.join(f'<a href="">Empty {i}</a>' for i in range(15))
                + ''.join(f'<a href="   \t\n">Whitespace {i}</a>' for i in range(10))
                + ''.join(f'<a href="javascript:void({i})">JS {i}</a>' for i in range(15))
                + '<a href="  JaVa\tScRiPt:\nalert(1)">JS Obfuscated</a>'
                + ''.join('<a href="/dup">Dup</a>' for _ in range(15))
            )
            tail_links = ''.join(f'<a href="/tail-{i}">Tail {i}</a>' for i in range(50))
            page = (
                '<!doctype html><meta charset="utf-8"><title>Read links dedup fixture</title>'
                '<main>'
                f'<section id="noise-links">{leading_noise}</section>'
                '<section id="kinds">'
                '<a href="/dup">Dup Different Text</a>'
                '<a href="/dup-2">Dup</a>'
                '<a href="/about">About</a>'
                '<a href="#section">Jump</a>'
                '<a href="mailto:hi@example.com">Email</a>'
                '<a href="/javascript:doc">JS Doc</a>'
                '<a href="/icon"></a>'
                '<svg><a href="/svg-ignored"><text>SVG</text></a></svg>'
                '</section>'
                '<section id="scoped-dup">'
                '<a href="/vis-after-hidden" style="display:none">Hidden First</a>'
                '<a href="">Scoped Empty</a>'
                '<a href="javascript:void(0)">Scoped JS</a>'
                '<a href="/vis-after-hidden">Hidden First</a>'
                '<a href="/scoped-ok">Scoped OK</a>'
                '<a href="/scoped-ok">Scoped OK</a>'
                '</section>'
                f'<section id="tail-links">{tail_links}</section>'
                '</main>'
            )
        if self.path == "/snapshot-ax-states":
            page = (
                '<!doctype html><meta charset="utf-8"><title>Snapshot AX states fixture</title>'
                '<button id="ax-plain-btn" type="button">Plain Button</button>'
                '<input id="ax-plain-input" type="text" aria-label="Plain Input">'
                '<input id="ax-valid-email" type="email" value="a@b.com" aria-label="Valid Email">'
                '<select id="ax-plain-select" aria-label="Plain Select"><option>One</option></select>'
                '<div id="ax-plain-listbox" role="listbox" aria-label="Plain Listbox"><div role="option">Alpha</div></div>'
                '<div id="ax-false-listbox" role="listbox" aria-label="False Multiselect" aria-multiselectable="false"><div role="option">Beta</div></div>'
                '<input id="ax-ro-native" readonly aria-label="Readonly Input">'
                '<textarea id="ax-ro-textarea" readonly aria-label="Readonly Area"></textarea>'
                '<input id="ax-ro-aria" aria-readonly="true" aria-label="Aria Readonly Input">'
                '<input id="ax-ro-aria-false" aria-readonly="false" aria-label="Aria Readonly False">'
                '<input id="ax-inv-true" aria-invalid="true" aria-label="Invalid True">'
                '<input id="ax-inv-grammar" aria-invalid="grammar" aria-label="Invalid Grammar">'
                '<input id="ax-inv-spelling" aria-invalid="spelling" aria-label="Invalid Spelling">'
                '<input id="ax-inv-false" aria-invalid="false" aria-label="Invalid False">'
                '<input id="ax-inv-native" type="email" value="not-an-email" aria-label="Native Invalid Email">'
                '<button id="ax-press-false" type="button" aria-pressed="false" onclick="this.setAttribute(\'aria-pressed\', this.getAttribute(\'aria-pressed\') === \'true\' ? \'false\' : \'true\')">Toggle Off</button>'
                '<button id="ax-press-true" type="button" aria-pressed="true">Toggle On</button>'
                '<button id="ax-press-mixed" type="button" aria-pressed="mixed">Toggle Mixed</button>'
                '<select id="ax-multi-native" multiple aria-label="Multi Select"><option>A</option><option>B</option></select>'
                '<div id="ax-multi-listbox" role="listbox" aria-label="Multi Listbox" aria-multiselectable="true"><div role="option">A</div><div role="option">B</div></div>'
            )
        if self.path == "/snapshot-viewport":
            cross_src = f"http://localhost:{self.server.server_port}/snapshot-viewport-cross"
            page = (
                '<!doctype html><meta charset="utf-8"><title>Snapshot viewport fixture</title>'
                '<style>'
                'html,body{margin:0;padding:0}'
                'body{width:2200px;height:2200px;position:relative}'
                'button,input{box-sizing:border-box}'
                '</style>'
                '<button id="vp-top" style="position:absolute;left:20px;top:20px;width:140px;height:40px">Top Button</button>'
                '<button id="vp-partial-right" style="position:absolute;left:780px;top:20px;width:80px;height:40px">Partial Right</button>'
                '<button id="vp-partial-bottom" style="position:absolute;left:20px;top:480px;width:120px;height:60px">Partial Bottom</button>'
                '<button id="vp-touch-right" style="position:absolute;left:800px;top:20px;width:80px;height:40px">Touch Right</button>'
                '<button id="vp-touch-bottom" style="position:absolute;left:20px;top:500px;width:120px;height:40px">Touch Bottom</button>'
                '<button id="vp-zero-w" aria-label="Zero Width" style="position:absolute;left:200px;top:20px;width:0;height:40px;padding:0;border:0"></button>'
                '<button id="vp-zero-h" aria-label="Zero Height" style="position:absolute;left:250px;top:20px;width:80px;height:0;padding:0;border:0"></button>'
                '<button id="vp-fixed" style="position:fixed;left:360px;top:10px;width:120px;height:36px">Fixed Action</button>'
                '<button id="vp-fixed-off" style="position:fixed;left:360px;top:-100px;width:120px;height:36px">Offscreen Fixed</button>'
                '<button id="vp-below" style="position:absolute;left:20px;top:1100px;width:140px;height:40px">Below Fold</button>'
                '<button id="vp-far-right" style="position:absolute;left:1500px;top:20px;width:140px;height:40px">Far Right</button>'
                '<button id="vp-transformed" style="position:absolute;left:500px;top:310px;width:120px;height:36px;transform:scale(1.1)">Transformed Button</button>'
                '<input id="vp-secret-pw" type="password" aria-label="Secret Password" value="SECRET_VP_PW_123" data-secret="SECRET_VP_ATTR" style="position:absolute;left:20px;top:90px;width:140px;height:30px">'
                '<input id="vp-secret-text" type="text" aria-label="Secret Text" value="SECRET_VP_TEXT_456" style="position:absolute;left:180px;top:90px;width:140px;height:30px">'
                '<div id="vp-secret-ce" contenteditable="true" role="textbox" aria-label="Secret Editor" style="position:absolute;left:340px;top:90px;width:140px;height:30px">SECRET_VP_CE_789</div>'
                '<div id="vp-clip" style="position:absolute;left:20px;top:150px;width:220px;height:80px;overflow:auto;border:1px solid #000">'
                '<button id="vp-clip-in" style="display:block;height:30px">Clip Inside</button>'
                '<div style="height:260px"></div>'
                '<button id="vp-clip-out" style="display:block;height:30px">Clip Below</button>'
                '</div>'
                '<iframe id="vp-same-frame" title="Same Origin Frame" src="/snapshot-viewport-frame" style="position:absolute;left:260px;top:150px;width:220px;height:140px;border:4px solid #000"></iframe>'
                '<iframe id="vp-offscreen-frame" title="Offscreen Same Frame" src="/snapshot-viewport-offscreen-frame" style="position:absolute;left:20px;top:1200px;width:220px;height:120px;border:0"></iframe>'
                f'<iframe id="vp-cross-frame" title="Cross Site Frame" src="{cross_src}" style="position:absolute;left:500px;top:150px;width:220px;height:120px;border:0"></iframe>'
            )
        if self.path == "/snapshot-viewport-frame":
            page = (
                '<!doctype html><meta charset="utf-8"><style>html,body{margin:0;padding:0}body{height:700px;position:relative}</style>'
                '<button id="frame-top" style="position:absolute;left:10px;top:10px;width:120px;height:32px">Frame Top Button</button>'
                '<button id="frame-bottom" style="position:absolute;left:10px;top:400px;width:140px;height:32px">Frame Bottom Button</button>'
                '<iframe id="vp-nested-frame" title="Nested Frame" src="/snapshot-viewport-nested" style="position:absolute;left:10px;top:60px;width:160px;height:60px;border:0"></iframe>'
            )
        if self.path == "/snapshot-viewport-nested":
            page = (
                '<!doctype html><meta charset="utf-8"><style>html,body{margin:0;padding:0}body{height:400px;position:relative}</style>'
                '<button id="nested-vis" style="position:absolute;left:5px;top:5px;width:120px;height:30px">Nested Visible</button>'
                '<button id="nested-off" style="position:absolute;left:5px;top:200px;width:120px;height:30px">Nested Offscreen</button>'
            )
        if self.path == "/snapshot-viewport-offscreen-frame":
            page = (
                '<!doctype html><meta charset="utf-8"><style>html,body{margin:0;padding:0}</style>'
                '<button id="off-frame-btn" style="position:absolute;left:10px;top:10px;width:160px;height:32px">Offscreen Frame Button</button>'
            )
        if self.path == "/snapshot-viewport-cross":
            page = (
                '<!doctype html><meta charset="utf-8"><style>html,body{margin:0;padding:0}</style>'
                '<button id="cross-secret-btn">CROSS_SITE_SECRET_BTN</button>'
            )
        if self.path == "/snapshot-viewport-budget":
            offscreen_buttons = "".join(
                f'<button style="position:absolute;left:20px;top:{1000 + i * 40}px;width:140px;height:30px">Offscreen {i}</button>'
                for i in range(650)
            )
            page = (
                '<!doctype html><meta charset="utf-8"><title>Snapshot viewport budget fixture</title>'
                '<style>html,body{margin:0;padding:0}body{height:30000px;position:relative}</style>'
                + offscreen_buttons
                + '<button style="position:absolute;left:20px;top:20px;width:160px;height:32px">Visible Match 1</button>'
                + '<button style="position:absolute;left:20px;top:70px;width:160px;height:32px">Visible Match 2</button>'
                + '<button style="position:absolute;left:20px;top:120px;width:160px;height:32px">Visible Match 3</button>'
                + '<button style="position:absolute;left:20px;top:170px;width:160px;height:32px">Visible Other</button>'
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
        if self.path == "/batch-hold":
            batch_step_started.set()
            batch_step_release.wait(timeout=15)
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(b"batch-hold-done")
            return
        if self.path == "/batch-wake":
            if batch_wake_armed.is_set():
                batch_wake_started.set()
                batch_wake_release.wait(timeout=15)
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(b"<!doctype html><title>Batch Wake</title><h1>batch-wake-done</h1>")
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
    check("40 tools advertised (history off)", len(client.call("tools/list")["result"]["tools"]) == 40)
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
                             ("#inert-field", "disabled"), ("#transparent-field", "not_visible"),
                             ("#visibility-hidden-field", "not_visible")]:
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
    # promise: #1717
    # A field that sets visibility: visible inside a visibility: hidden block shows and takes input (Gmail's compose window).
    value(input_tool("page_fill", "#shown-in-hidden", text="arrives"))
    check("a visible field inside a visibility:hidden block takes input",
          value(evaluate(client, tab, "document.querySelector('#shown-in-hidden').value"))["result"]["value"] == "arrives")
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
    check("snapshot refs use compact e-<8hex>-<seq> format", bool(re.fullmatch(r"e-[0-9a-f]{8}-[1-9][0-9]*", name_ref)), name_ref)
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
    for condition, requested in [("url", url + "/private-path"), ("urlPrefix", url + "/private-prefix"), ("text", "private-text"), ("selector", "#private-id")]:
        timeout = client.tool("page_wait", {"tabId": tab, condition: requested, "timeoutMs": 0})["result"]
        expected_unmet = "url" if condition == "urlPrefix" else condition
        check("wait identifies unmet " + condition, timeout["isError"] and
              timeout.get("structuredContent") == {"wait": {"unmet": expected_unmet}, "error": {"code": "timed_out"}} and requested not in json.dumps(timeout), timeout)
    value(client.tool("page_wait", {"tabId": tab, "urlPrefix": url + "/"}))
    check("wait matches urlPrefix", True)
    timeout = client.tool("page_wait", {"tabId": tab, "text": "Ready to continue", "selector": "#delayed-status",
                                        "state": "hidden", "timeoutMs": 100})["result"]
    check("wait reports the unmet state of an existing selector", timeout["structuredContent"]["wait"]["unmet"] == "selector")
    batch = client.tool("page_batch", {"tabId": tab, "steps": [
        {"tool": "page_wait", "arguments": {"url": url + "/other", "text": "unmatched", "selector": "#absent", "timeoutMs": 0}},
        {"tool": "page_click", "arguments": {"selector": "#go"}}
    ]})["result"]
    steps = batch["structuredContent"]["steps"]
    check("batch keeps the first unmet wait condition and skips the click", batch["isError"] and
          [step["status"] for step in steps] == ["failed", "not_run"] and
          steps[0]["structuredContent"]["wait"]["unmet"] == "url", batch)
    # page_batch must hold one tab-level busy lease across all steps (including waking a sleeping tab).
    batch_tab = value(client.tool("tab_open", {"url": url + "/batch-wake"}))["tabId"]
    value(client.tool("page_wait", {"tabId": batch_tab, "url": url + "/batch-wake"}))
    batch_peer = Client()
    batch_step_started.clear()
    batch_step_release.clear()
    holder_reply = {}
    def run_holder():
        holder_reply["res"] = evaluate(client, batch_tab, "fetch('/batch-hold').then(r => r.text())")
    holder_thread = threading.Thread(target=run_holder)
    holder_thread.start()
    check("standalone tool enters /batch-hold barrier", batch_step_started.wait(timeout=15))
    busy_batch = batch_peer.tool("page_batch", {"tabId": batch_tab, "steps": [{"tool": "page_read"}]})["result"]
    check("page_batch fails upfront with tab_busy while another tool holds the tab",
          busy_batch.get("isError") is True
          and busy_batch.get("structuredContent") == {"error": {"code": "tab_busy"}},
          busy_batch)
    batch_step_release.set()
    holder_thread.join(timeout=15)
    check("standalone holder completes after releasing barrier",
          not holder_thread.is_alive()
          and value(holder_reply["res"])["result"]["value"] == "batch-hold-done",
          holder_reply.get("res"))
    handoff_batch_tab = value(client.tool("tab_open", {"url": url + "/batch-wake", "windowless": True, "handoffCapable": True}))["tabId"]
    value(client.tool("page_wait", {"tabId": handoff_batch_tab, "url": url + "/batch-wake"}))
    batch_step_started.clear()
    batch_step_release.clear()
    def send_tool_async(cli, name, arguments):
        cli.next_id += 1
        req_id = cli.next_id
        cli.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": req_id, "method": "tools/call",
                                         "params": {"name": name, "arguments": arguments}}).encode() + b"\n")
        cli.proc.stdin.flush()
        return req_id
    early = bytearray()
    def read_one_reply(cli, timeout=15):
        # Replies to calls sent together can arrive together. A buffered readline would keep the second one, and select
        # would then wait for a reply that is already here (#2768's CI run), so what comes after the first line is kept.
        while b"\n" not in early:
            assert select.select([cli.proc.stdout], [], [], timeout)[0], "MCP response timeout"
            data = os.read(cli.proc.stdout.fileno(), 65536)
            assert data, "MCP connection closed"
            early.extend(data)
        line, _, rest = bytes(early).partition(b"\n")
        early[:] = rest
        return json.loads(line)
    in_flight_batch_id = send_tool_async(client, "page_batch", {"tabId": handoff_batch_tab, "steps": [
        {"tool": "page_evaluate", "arguments": {"expression": "fetch('/batch-hold').then(r => r.text())"}},
        {"tool": "page_read"},
    ]})
    check("multi-step page_batch enters /batch-hold barrier", batch_step_started.wait(timeout=15))
    conc_batch_id = send_tool_async(client, "page_batch", {"tabId": handoff_batch_tab, "steps": [{"tool": "page_read"}]})
    conc_read_id = send_tool_async(client, "page_read", {"tabId": handoff_batch_tab})
    conc_handoff_id = send_tool_async(client, "tab_handoff", {"tabId": handoff_batch_tab, "action": "start"})
    immediate_replies = {}
    for _ in range(3):
        msg = read_one_reply(client)
        immediate_replies[msg["id"]] = msg["result"]
    check("concurrent page_batch during page_batch fails upfront with tab_busy",
          immediate_replies[conc_batch_id].get("isError") is True
          and immediate_replies[conc_batch_id].get("structuredContent") == {"error": {"code": "tab_busy"}},
          immediate_replies[conc_batch_id])
    check("concurrent page_read during page_batch fails with tab_busy",
          immediate_replies[conc_read_id].get("isError") is True
          and immediate_replies[conc_read_id].get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          immediate_replies[conc_read_id])
    check("concurrent tab_handoff during page_batch fails with tab_busy",
          immediate_replies[conc_handoff_id].get("isError") is True
          and immediate_replies[conc_handoff_id].get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          immediate_replies[conc_handoff_id])
    batch_step_release.set()
    finished_batch = read_one_reply(client)
    check("in-flight multi-step page_batch succeeds across all steps",
          finished_batch["id"] == in_flight_batch_id
          and finished_batch["result"].get("isError") is False
          and [s["status"] for s in finished_batch["result"]["structuredContent"]["steps"]] == ["succeeded", "succeeded"],
          finished_batch)
    check("page_read succeeds once page_batch releases its lease",
          "batch-wake-done" in value(client.tool("page_read", {"tabId": handoff_batch_tab}))["text"])
    value(client.tool("tab_close", {"tabId": handoff_batch_tab}))
    value(client.tool("tab_update", {"tabId": batch_tab, "sleep": True}))
    batch_wake_started.clear()
    batch_wake_release.clear()
    batch_wake_armed.set()
    wake_batch_reply = {}
    def run_wake_batch():
        wake_batch_reply["res"] = client.tool("page_batch", {"tabId": batch_tab, "steps": [
            {"tool": "page_read"},
            {"tool": "page_read"},
        ]})
    wake_thread = threading.Thread(target=run_wake_batch)
    wake_thread.start()
    check("sleeping-tab page_batch enters /batch-wake barrier", batch_wake_started.wait(timeout=15))
    wake_busy_batch = batch_peer.tool("page_batch", {"tabId": batch_tab, "steps": [{"tool": "page_read"}]})["result"]
    wake_busy_read = batch_peer.tool("page_read", {"tabId": batch_tab})["result"]
    wake_busy_close = batch_peer.tool("tab_close", {"tabId": batch_tab})["result"]
    wake_busy_handoff = batch_peer.tool("tab_handoff", {"tabId": batch_tab, "action": "start"})["result"]
    wake_busy_sleep = batch_peer.tool("tab_update", {"tabId": batch_tab, "sleep": True})["result"]
    wake_busy_sleep_title = batch_peer.tool("tab_update", {"tabId": batch_tab, "title": "ShouldNotStick", "sleep": True})["result"]
    batch_tab_after_reject = next(t for t in tabs(batch_peer) if t["id"] == batch_tab)
    wake_busy_title = batch_peer.tool("tab_update", {"tabId": batch_tab, "title": "RenamedWhileBusy", "muted": True})["result"]
    batch_tab_after_rename = next(t for t in tabs(batch_peer) if t["id"] == batch_tab)
    check("concurrent page_batch fails with tab_busy while batch wakes sleeping tab",
          wake_busy_batch.get("isError") is True
          and wake_busy_batch.get("structuredContent") == {"error": {"code": "tab_busy"}},
          wake_busy_batch)
    check("concurrent page_read fails with tab_busy while batch wakes sleeping tab",
          wake_busy_read.get("isError") is True
          and wake_busy_read.get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          wake_busy_read)
    check("concurrent tab_close fails with tab_busy while batch wakes sleeping tab",
          wake_busy_close.get("isError") is True
          and wake_busy_close.get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          wake_busy_close)
    check("concurrent tab_handoff fails with tab_busy while batch wakes sleeping tab",
          wake_busy_handoff.get("isError") is True
          and wake_busy_handoff.get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          wake_busy_handoff)
    check("concurrent tab_update(sleep=true) fails with tab_busy while batch wakes sleeping tab",
          wake_busy_sleep.get("isError") is True
          and wake_busy_sleep.get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          wake_busy_sleep)
    check("concurrent tab_update(sleep=true, title=...) rejects atomically without renaming",
          wake_busy_sleep_title.get("isError") is True
          and wake_busy_sleep_title.get("structuredContent", {}).get("error", {}).get("code") == "tab_busy"
          and batch_tab_after_reject.get("title") != "ShouldNotStick",
          {"reply": wake_busy_sleep_title, "tab": batch_tab_after_reject})
    check("concurrent tab_update(title=..., muted=...) stays allowed while tab is busy",
          wake_busy_title.get("isError") is False
          and batch_tab_after_rename.get("title") == "RenamedWhileBusy",
          {"reply": wake_busy_title, "tab": batch_tab_after_rename})
    batch_wake_release.set()
    wake_thread.join(timeout=15)
    batch_wake_armed.clear()
    check("sleeping-tab multi-step page_batch finished", not wake_thread.is_alive())
    wake_res = wake_batch_reply["res"]["result"]
    check("sleeping-tab multi-step page_batch forwards heldLease and succeeds",
          wake_res.get("isError") is False
          and [s["status"] for s in wake_res["structuredContent"]["steps"]] == ["succeeded", "succeeded"],
          wake_res)
    check("page_read succeeds after sleeping-tab page_batch completes",
          "batch-wake-done" in value(batch_peer.tool("page_read", {"tabId": batch_tab}))["text"])
    failed_batch = client.tool("page_batch", {"tabId": batch_tab, "steps": [
        {"tool": "page_wait", "arguments": {"selector": "#absent", "timeoutMs": 0}},
        {"tool": "page_read"},
    ]})["result"]
    check("failed page_batch releases its lease for subsequent calls",
          failed_batch.get("isError") is True
          and "batch-wake-done" in value(batch_peer.tool("page_read", {"tabId": batch_tab}))["text"],
          failed_batch)
    batch_peer.close()
    value(client.tool("tab_close", {"tabId": batch_tab}))
    # Cancelling an in-flight slow-path handoffCapable windowless tab_open must roll back its handoffs entry.
    # Pipeline tab_open (with viewport + captureNetwork so it enters the async setup Task), tabs_list(ownedOnly=True),
    # and notifications/cancelled in one write: waitUntil sleeps 50 ms on browser.isCreated, so tabs_list sees the
    # in-flight tabId before cancellation triggers rollbackWindowlessTab.
    before_owned_ids = {t["id"] for t in value(client.tool("tabs_list", {"ownedOnly": True}))}
    client.next_id += 1
    rollback_open_id = client.next_id
    client.next_id += 1
    rollback_list_id = client.next_id
    client.proc.stdin.write(
        (
            json.dumps({
                "jsonrpc": "2.0",
                "id": rollback_open_id,
                "method": "tools/call",
                "params": {
                    "name": "tab_open",
                    "arguments": {
                        "url": url + "/batch-wake",
                        "windowless": True,
                        "handoffCapable": True,
                        "captureNetwork": True,
                        "width": 800,
                        "height": 600,
                    },
                },
            }) + "\n"
            + json.dumps({
                "jsonrpc": "2.0",
                "id": rollback_list_id,
                "method": "tools/call",
                "params": {"name": "tabs_list", "arguments": {"ownedOnly": True}},
            }) + "\n"
            + json.dumps({
                "jsonrpc": "2.0",
                "method": "notifications/cancelled",
                "params": {"requestId": rollback_open_id},
            }) + "\n"
        ).encode()
    )
    client.proc.stdin.flush()
    rollback_replies = {}
    for _ in range(2):
        msg = read_one_reply(client)
        rollback_replies[msg["id"]] = msg
    rollback_list_msg = rollback_replies[rollback_list_id]
    cancelled_open_msg = rollback_replies[rollback_open_id]
    in_flight_handoff_tabs = [
        t for t in value(rollback_list_msg)
        if t.get("windowless") and t["id"] not in before_owned_ids
    ]
    check("in-flight handoffCapable windowless tab is visible in tabs_list(ownedOnly=True)",
          len(in_flight_handoff_tabs) == 1, in_flight_handoff_tabs)
    rolled_back_handoff_id = in_flight_handoff_tabs[0]["id"]
    check("cancelled slow-path handoffCapable tab_open returns error",
          cancelled_open_msg["result"].get("isError") is True,
          cancelled_open_msg)
    eventually(lambda: all(t["id"] != rolled_back_handoff_id for t in value(client.tool("tabs_list", {"ownedOnly": True}))))
    check("rolled-back handoffCapable tab is gone from tabs_list(ownedOnly=True)", True)
    for handoff_action, extra in [("status", {}), ("wait", {"timeoutMs": 1000}), ("cancel", {})]:
        rollback_handoff_res = client.tool("tab_handoff", {
            "tabId": rolled_back_handoff_id,
            "action": handoff_action,
            **extra,
        })["result"]
        check(f"rolled-back handoffCapable tab rejects tab_handoff {handoff_action} with tab_unavailable",
              rollback_handoff_res.get("isError") is True
              and rollback_handoff_res.get("structuredContent", {}).get("error", {}).get("code") == "tab_unavailable",
              rollback_handoff_res)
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
    # #go is centred in view rather than read at the page's top: in CI's 686×614 window it sits below the fold, where an
    # x/y click is refused as outside the viewport.
    centre_go = "document.querySelector('#go').scrollIntoView({block: 'center', inline: 'center'});"
    value(evaluate(client, tab, centre_go + " document.querySelector('#name').value = 'coord-preserved'; true"))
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
    value(evaluate(client, tab, centre_go + " true"))
    value(client.tool("page_click", {"tabId": tab, "x": click_x, "y": click_y}))
    check("viewport x/y click still hits after fullPage and element screenshots", value(evaluate(client, tab, "document.querySelector('#out').textContent"))["result"]["value"] == "coord-preserved")
    # On-screen shown tab fullPage, beyond-viewport selector, nativeResolution, and repeated 1/sec captures (#1834).
    vis_tab = value(client.tool("tab_open", {"url": url + "/screenshot-visible-beyond"}))["tabId"]
    eventually(lambda: any(t["id"] == vis_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": vis_tab, "url": url + "/screenshot-visible-beyond"}))
    value(client.tool("tab_show", {"tabId": vis_tab}))
    vis_vp = client.tool("page_screenshot", {"tabId": vis_tab})["result"]
    vis_vp_meta = json.loads(vis_vp["content"][1]["text"])
    vis_btn = value(evaluate(client, vis_tab, "(() => { const r = document.querySelector('#vis-btn').getBoundingClientRect(); return {x: r.left + r.width / 2, y: r.top + r.height / 2, vw: document.documentElement.clientWidth, vh: document.documentElement.clientHeight}; })()"))["result"]["value"]
    vis_click_x = vis_btn["x"] * vis_vp_meta["width"] / vis_btn["vw"]
    vis_click_y = vis_btn["y"] * vis_vp_meta["height"] / vis_btn["vh"]
    value(evaluate(client, vis_tab, "window.scrollTo(0, 500); true"))
    eventually(lambda: value(evaluate(client, vis_tab, "window.scrollY"))["result"]["value"] >= 450)
    vis_full = client.tool("page_screenshot", {"tabId": vis_tab, "fullPage": True, "format": "png"})["result"]
    vis_full_w, vis_full_h, vis_full_px = decode_png(base64.b64decode(vis_full["content"][0]["data"]))
    vis_full_rgb = vis_full_px(vis_full_w // 2, vis_full_h // 2)
    vis_scroll_after = value(evaluate(client, vis_tab, "window.scrollY"))["result"]["value"]
    check("on-screen fullPage PNG keeps scrollY and captures blue canvas",
          not vis_full["isError"] and vis_scroll_after >= 450 and vis_full_h == 1280
          and abs(vis_full_rgb[0] - 0x22) < 30 and abs(vis_full_rgb[1] - 0x66) < 30 and abs(vis_full_rgb[2] - 0xCC) < 30,
          detail=(vis_full_w, vis_full_h, vis_scroll_after, vis_full_rgb))
    vis_full_nat = client.tool("page_screenshot", {"tabId": vis_tab, "fullPage": True, "nativeResolution": True})["result"]
    vis_nat_w, vis_nat_h, _ = decode_png(base64.b64decode(vis_full_nat["content"][0]["data"]))
    # The page's own width, not a number: CI's window shows it 686 px wide at 1x.
    check("on-screen nativeResolution fullPage returns valid tall PNG",
          not vis_full_nat["isError"] and vis_nat_h >= 2800 and vis_nat_w >= vis_btn["vw"] and vis_nat_w > vis_full_w,
          detail=(vis_nat_w, vis_nat_h, vis_btn["vw"], vis_full_w))
    vis_sel = client.tool("page_screenshot", {"tabId": vis_tab, "selector": "#tall", "format": "png"})["result"]
    vis_sel_w, vis_sel_h, vis_sel_px = decode_png(base64.b64decode(vis_sel["content"][0]["data"]))
    vis_sel_rgb = vis_sel_px(vis_sel_w // 2, vis_sel_h // 2)
    check("on-screen beyond-viewport selector PNG captures tall target",
          not vis_sel["isError"] and vis_sel_h == 1280 and vis_sel_w < vis_sel_h
          and abs(vis_sel_rgb[0] - 0x22) < 30 and abs(vis_sel_rgb[1] - 0x66) < 30 and abs(vis_sel_rgb[2] - 0xCC) < 30,
          detail=(vis_sel_w, vis_sel_h, vis_sel_rgb))
    vis_sel_nat = client.tool("page_screenshot", {"tabId": vis_tab, "selector": "#tall", "nativeResolution": True})["result"]
    vis_sn_w, vis_sn_h, _ = decode_png(base64.b64decode(vis_sel_nat["content"][0]["data"]))
    check("on-screen nativeResolution beyond-viewport selector returns valid PNG",
          not vis_sel_nat["isError"] and vis_sn_h >= 1400 and vis_sn_w >= 240,
          detail=(vis_sn_w, vis_sn_h))
    loop_ok = True
    for idx in range(3):
        if idx > 0:
            time.sleep(1.0)
        shot_i = client.tool("page_screenshot", {"tabId": vis_tab, "fullPage": True})["result"]
        if shot_i["isError"]:
            loop_ok = False
            break
    check("repeated 1/sec on-screen fullPage captures succeed", loop_ok)
    value(evaluate(client, vis_tab, "window.scrollTo(0, 0); true"))
    eventually(lambda: value(evaluate(client, vis_tab, "window.scrollY"))["result"]["value"] == 0)
    value(client.tool("page_click", {"tabId": vis_tab, "x": vis_click_x, "y": vis_click_y}))
    check("on-screen viewport coordinate scale survives fullPage and beyond-viewport captures",
          value(evaluate(client, vis_tab, "window.visClicks"))["result"]["value"] == 1)
    value(client.tool("tab_show", {"tabId": tab}))
    value(client.tool("tab_close", {"tabId": vis_tab}))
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
    value(evaluate(client, scrolled_tab, """
        document.body.insertAdjacentHTML('beforeend', `
          <button id="next" style="position:fixed;inset:0 auto auto 0;width:100px;height:50px">
            <span>Next</span></button>
          <div id="mask" style="position:fixed;inset:0"></div>
          <button id="far" style="position:absolute;top:9000px">Far</button>`);
        window.clicks = 0; document.addEventListener('click', () => clicks++); true
    """))
    def wait_target(selector, state="actionable", timeout=0):
        return client.tool("page_wait", {"tabId": scrolled_tab, "selector": selector, "state": state, "timeoutMs": timeout})
    def wait_state():
        return value(evaluate(client, scrolled_tab, "[scrollY, window.clicks, document.activeElement.tagName]"))["result"]["value"]
    before_wait = wait_state()
    value(wait_target("#next", "visible"))
    check("covered button is not actionable", wait_target("#next")["result"]["isError"])
    value(evaluate(client, scrolled_tab, "document.querySelector('#mask').style.pointerEvents = 'none'"))
    value(wait_target("#next"))
    value(evaluate(client, scrolled_tab, "document.querySelector('#next').disabled = true"))
    check("visible disabled button is not actionable", wait_target("#next")["result"]["isError"])
    value(evaluate(client, scrolled_tab, "document.querySelector('#next').disabled = false"))
    check("actionable requires one match", wait_target("button")["result"]["isError"])
    check("actionable does not reveal offscreen controls", wait_target("#far")["result"]["isError"])
    value(wait_target("#next"))
    value(evaluate(client, scrolled_tab, "document.querySelector('#next').disabled = true; setTimeout(() => document.querySelector('#next').disabled = false, 200)"))
    value(wait_target("#next", timeout=3000))
    for selector in ["#absent", "#hidden-box", "#zero-box"]:
        check(selector + " has no actionable hit area", wait_target(selector)["result"]["isError"])
    after_wait = wait_state()
    check("waiting did not scroll, click or focus", before_wait == after_wait and before_wait[1] == 0,
          (before_wait, after_wait))
    value(client.tool("page_click", {"tabId": scrolled_tab, "selector": "#next"}))
    check("explicit click after actionable wait fires once", wait_state()[1] == 1)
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
    # A tab whose first load was a 204 never showed a page: it was exported as an empty PDF.
    no_page = value(client.tool("tab_open", {"url": url + "/no-content", "windowless": True}))["tabId"]
    asked = time.monotonic()
    refused_pdf = client.tool("page_pdf", {"tabId": no_page})["result"]
    check("PDF export of a tab that never showed a page is refused at once",
          refused_pdf["isError"] and refused_pdf.get("structuredContent", {}).get("error", {}).get("code") == "page_unavailable"
          and time.monotonic() - asked < 10, refused_pdf)
    value(client.tool("tab_close", {"tabId": no_page}))
    # Set up a replacement deliberately; a previously retained ref must never follow it.
    value(evaluate(client, tab, "document.querySelector('#name').replaceWith(document.querySelector('#name').cloneNode(true)); true"))
    check("detached ref cannot retarget replacement", client.tool("page_click", {"tabId": tab, "ref": name_ref})["result"]["isError"])
    check("stale ref screenshot returns tool error", client.tool("page_screenshot", {"tabId": tab, "ref": name_ref})["result"]["isError"])
    # #1158 (locked by MCPScreenshotTests.theViewportCaptureNeverAsksForTheDevicePixelRatio)
    # A WebKit tab answers the layout metrics and the capture, not the frame tree that reading devicePixelRatio
    # needs; #1158 read it for every capture, so a plain page_screenshot of a DRM site came back as an error.
    webkit_tab = value(client.tool("tab_open", {"url": url.replace("127.0.0.1", "localhost") + "/webkit"}))["tabId"]
    eventually(lambda: any(t["id"] == webkit_tab and t["loaded"] for t in tabs(client)))
    # "loaded" in tabs_list says the tab isn't asleep, not that its page is there. Until it is, Cra refuses the capture
    # (#1554): only that answer is asked again, so any other error still fails here.
    def webkit_capture():
        shot = client.tool("page_screenshot", {"tabId": webkit_tab})["result"]
        waiting = shot["isError"] and "no committed document" in shot["content"][0].get("text", "")
        return None if waiting else shot
    webkit_shot = eventually(webkit_capture)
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
    opened_click = value(client.tool("page_click", {"tabId": agent_tab, "selector": "#next"}))
    child = eventually(lambda: next((t for t in tabs(client) if t["url"] == url + "/link-child"), None))
    check("a new link tab names its live source", child.get("openerTabId") == agent_tab, child)
    check("changes reports new child tab ID in observedChildTabIds",
          isinstance(opened_click.get("changes"), dict) and opened_click["changes"].get("observedChildTabIds") == [child["id"]],
          opened_click)
    # Clicking again without opening a tab omits observedChildTabIds and does not re-report the older child.
    value(evaluate(client, agent_tab, "(() => { const b = document.createElement('button'); b.id = 'plain-btn'; b.textContent = 'Plain'; document.body.appendChild(b); return true; })()"))
    plain_click = value(client.tool("page_click", {"tabId": agent_tab, "selector": "#plain-btn"}))
    plain_changes = plain_click.get("changes")
    check("older child is not re-reported and observedChildTabIds is omitted when none appeared",
          not (isinstance(plain_changes, dict) and "observedChildTabIds" in plain_changes), plain_click)
    # changes=false preserves no-changes semantics even when a new child tab opens.
    value(evaluate(client, agent_tab, "Object.assign(document.querySelector('#next'), {target:'_blank', href:'/link-child-quiet'}); true"))
    quiet_click = value(client.tool("page_click", {"tabId": agent_tab, "selector": "#next", "changes": False}))
    quiet_child = eventually(lambda: next((t for t in tabs(client) if t["url"] == url + "/link-child-quiet"), None))
    check("changes=false omits changes and observedChildTabIds", "changes" not in quiet_click, quiet_click)
    value(client.tool("tab_close", {"tabId": quiet_child["id"]}))
    # A delayed open on the same parent tab landing in the observation window is reported as co-occurring (not causal),
    # while a tab opened concurrently elsewhere during the same window is excluded.
    value(evaluate(client, agent_tab, """(() => {
        const b = document.createElement('button'); b.id = 'slow-btn'; b.textContent = 'Slow';
        b.onclick = () => {
            setTimeout(() => window.open('/delayed-child', '_blank'), 80);
            fetch('/slow-navigation');
        };
        document.body.appendChild(b);
        return true;
    })()"""))
    concurrent_other = []
    def open_other_during_window():
        time.sleep(0.08)
        other_client = Client()
        try:
            concurrent_other.append(value(other_client.tool("tab_open", {"url": url + "/next?other=1"}))["tabId"])
        finally:
            other_client.close()
    other_thread = threading.Thread(target=open_other_during_window)
    other_thread.start()
    delayed_click = value(client.tool("page_click", {"tabId": agent_tab, "selector": "#slow-btn"}))
    other_thread.join(timeout=10)
    check("concurrent unrelated tab opened", len(concurrent_other) == 1, concurrent_other)
    other_tab = concurrent_other[0]
    delayed_child = eventually(lambda: next((t for t in tabs(client) if t["url"] == url + "/delayed-child"), None))
    delayed_ids = delayed_click["changes"].get("observedChildTabIds", []) if isinstance(delayed_click.get("changes"), dict) else []
    check("co-occurring delayed child of same parent is observed while concurrent unrelated tab is excluded",
          delayed_child["id"] in delayed_ids and other_tab not in delayed_ids and child["id"] not in delayed_ids,
          {"observed": delayed_ids, "delayed": delayed_child["id"], "other": other_tab})
    value(client.tool("tab_close", {"tabId": delayed_child["id"]}))
    value(client.tool("tab_close", {"tabId": other_tab}))
    # A child opened and closed before the changes window ends is not reported.
    value(evaluate(client, agent_tab, """(() => {
        const b = document.createElement('button'); b.id = 'close-child-btn'; b.textContent = 'Ephemeral';
        b.onclick = () => {
            const w = window.open('/ephemeral-child', '_blank');
            setTimeout(() => { if (w) w.close(); }, 20);
            fetch('/slow-navigation');
        };
        document.body.appendChild(b);
        return true;
    })()"""))
    ephemeral_click = value(client.tool("page_click", {"tabId": agent_tab, "selector": "#close-child-btn"}))
    ephemeral_changes = ephemeral_click.get("changes")
    check("a child closed during the observation window is omitted",
          not (isinstance(ephemeral_changes, dict) and "observedChildTabIds" in ephemeral_changes), ephemeral_click)
    # A windowless parent never reports observedChildTabIds.
    wl_tab = value(client.tool("tab_open", {"url": url + "/next?wl=1", "windowless": True}))["tabId"]
    value(client.tool("page_wait", {"tabId": wl_tab, "selector": "#next"}))
    value(evaluate(client, wl_tab, "Object.assign(document.querySelector('#next'), {target:'_blank', href:'/wl-child'}); true"))
    wl_click = value(client.tool("page_click", {"tabId": wl_tab, "selector": "#next"}))
    wl_changes = wl_click.get("changes")
    check("windowless parent omits observedChildTabIds",
          not (isinstance(wl_changes, dict) and "observedChildTabIds" in wl_changes), wl_click)
    value(client.tool("tab_close", {"tabId": wl_tab}))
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
    # Cancelling page_console(clear=true) during its 200 ms first-capture sleep must fail
    # with page_unavailable and leave the buffered entry intact.
    console_cancel_tab = value(client.tool("tab_open", {"url": url + "/next?console-cancel=1"}))["tabId"]
    value(client.tool("page_wait", {"tabId": console_cancel_tab, "url": url + "/next?console-cancel=1"}))
    value(evaluate(client, console_cancel_tab, "console.log('keep-after-cancel'); true"))
    console_cancel_id = send_tool_async(client, "page_console", {"tabId": console_cancel_tab, "clear": True})
    time.sleep(0.08)
    client.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": console_cancel_id}}).encode() + b"\n")
    client.proc.stdin.flush()
    cancelled_console = read_one_reply(client)
    check("cancelled first page_console(clear=true) returns page_unavailable",
          cancelled_console["id"] == console_cancel_id
          and cancelled_console["result"].get("isError") is True
          and cancelled_console["result"].get("structuredContent", {}).get("error", {}).get("code") == "page_unavailable",
          cancelled_console)
    kept_after_cancel = value(client.tool("page_console", {"tabId": console_cancel_tab}))
    check("cancelled first page_console(clear=true) preserves buffered entry",
          any("keep-after-cancel" in e.get("text", "") for e in kept_after_cancel.get("entries", [])),
          kept_after_cancel)
    value(client.tool("tab_close", {"tabId": console_cancel_tab}))
    # A JS dialog opening during page_console(clear=true)'s 200 ms first-capture sleep must fail
    # with tab_busy and leave the buffered entry intact after the dialog is dismissed.
    console_dialog_tab = value(client.tool("tab_open", {"url": url + "/next?console-dialog=1"}))["tabId"]
    value(client.tool("page_wait", {"tabId": console_dialog_tab, "url": url + "/next?console-dialog=1"}))
    value(evaluate(client, console_dialog_tab, "console.log('keep-after-dialog'); setTimeout(() => alert('mid-sleep'), 60); true"))
    dialog_console = client.tool("page_console", {"tabId": console_dialog_tab, "clear": True})["result"]
    check("dialog during first page_console(clear=true) returns tab_busy",
          dialog_console.get("isError") is True
          and dialog_console.get("structuredContent", {}).get("error", {}).get("code") == "tab_busy",
          dialog_console)
    value(client.tool("page_dialog", {"tabId": console_dialog_tab, "action": "dismiss"}))
    kept_after_dialog = value(client.tool("page_console", {"tabId": console_dialog_tab}))
    check("dialog during first page_console(clear=true) preserves buffered entry",
          any("keep-after-dialog" in e.get("text", "") for e in kept_after_dialog.get("entries", [])),
          kept_after_dialog)
    value(client.tool("tab_close", {"tabId": console_dialog_tab}))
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
    pending = client.tool("page_wait", {"tabId": tab, "timeoutMs": 100})["result"]
    check("same-fragment no-op navigation has bounded wait", pending["isError"])
    check("an uncommitted navigation is distinguished from the old page", pending["structuredContent"]["wait"]["unmet"] == "navigation", pending)
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/#same"}))
    check("wait recovers after navigation never commits", True)
    value(client.tool("page_navigate", {"tabId": tab, "url": url + "/#different"}))
    value(client.tool("page_wait", {"tabId": tab, "url": url + "/#different"}))
    check("same-document fragment navigation is observed", value(client.tool("page_read", {"tabId": tab}))["url"] == url + "/#different")
    value(evaluate(client, tab, "document.body.insertAdjacentHTML('beforeend','<svg><a href=/svg-link><text>SVG link</text></a></svg>')"))
    check("page read tolerates SVG links", "MCP integration" in value(client.tool("page_read", {"tabId": tab}))["text"])

    value(evaluate(client, tab, "document.body.innerText='漢'.repeat(150000); true"))
    offset = 0
    read_document = None
    recovered_text = ""
    while True:
        part = value(client.tool("page_read", {"tabId": tab, "offset": offset}))
        if offset == 0: read_document = part.get("document")
        check("pagination keeps the same document", bool(read_document) and part.get("document") == read_document)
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
    excerpt = value(client.tool("page_read", {"tabId": read_tab, "selector": "#root-link", "maxChars": 4, "links": False}))
    check("short text read omits links and preserves pagination", excerpt["text"] == "Root" and excerpt["nextOffset"] == 4 and "links" not in excerpt)
    default_read = value(client.tool("page_read", {"tabId": read_tab}))
    check("default page_read without selector keeps whole-document behavior",
          "Scoped Article" in default_read["text"] and "SIBLING_ONLY_TEXT" in default_read["text"]
          and set(default_read) == {"title", "url", "text", "nextOffset", "links", "contentTrust"}
          | ({"document"} if default_read["nextOffset"] is not None else set()))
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
    links_tab = value(client.tool("tab_open", {"url": url + "/read-links"}))["tabId"]
    eventually(lambda: any(t["id"] == links_tab and t["loaded"] for t in tabs(client)))
    value(client.tool("page_wait", {"tabId": links_tab, "url": url + "/read-links"}))
    full_links_read = value(client.tool("page_read", {"tabId": links_tab}))
    full_links = full_links_read["links"]
    check("full-page page_read filters empty/javascript hrefs and deduplicates (text, url) before 50-link cap",
          len(full_links) == 50
          and full_links[0] == {"text": "Dup", "url": url + "/dup"}
          and full_links[1] == {"text": "Dup Different Text", "url": url + "/dup"}
          and full_links[2] == {"text": "Dup", "url": url + "/dup-2"}
          and full_links[3] == {"text": "About", "url": url + "/about"}
          and full_links[4] == {"text": "Jump", "url": url + "/read-links#section"}
          and full_links[5] == {"text": "Email", "url": "mailto:hi@example.com"}
          and full_links[6] == {"text": "JS Doc", "url": url + "/javascript:doc"}
          and full_links[7] == {"text": "", "url": url + "/icon"}
          and full_links[8] == {"text": "Hidden First", "url": url + "/vis-after-hidden"}
          and full_links[9] == {"text": "Scoped OK", "url": url + "/scoped-ok"}
          and full_links[-1] == {"text": "Tail 39", "url": url + "/tail-39"}
          and all(link["url"] != url + "/read-links" for link in full_links)
          and all(not link["url"].lower().startswith("javascript:") for link in full_links)
          and all("/svg-ignored" not in link["url"] for link in full_links)
          and len({(link["text"], link["url"]) for link in full_links}) == 50,
          {"count": len(full_links), "head": full_links[:10], "tail": full_links[-3:]})
    offset_read = value(client.tool("page_read", {"tabId": links_tab, "offset": 5, "maxChars": 20}))
    check("offset > 0 page_read keeps exact key set with deduplicated links and document",
          set(offset_read) == {"title", "url", "text", "nextOffset", "links", "contentTrust", "document"}
          and offset_read["links"] == full_links,
          offset_read)
    no_links_read = value(client.tool("page_read", {"tabId": links_tab, "links": False}))
    check("links=false omits links key on /read-links", "links" not in no_links_read)
    scoped_dup = value(client.tool("page_read", {"tabId": links_tab, "selector": "#scoped-dup"}))
    check("scoped page_read skips hidden duplicate before visible link and drops empty/javascript/visible duplicates",
          scoped_dup["links"] == [
              {"text": "Hidden First", "url": url + "/vis-after-hidden"},
              {"text": "Scoped OK", "url": url + "/scoped-ok"},
          ],
          scoped_dup["links"])
    value(client.tool("tab_close", {"tabId": links_tab}))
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
    # Compact page_snapshot on existing multi-row /read-selector (links, password, iframe, emoji).
    def decode_compact(payload):
        if payload.get("columns") != ["role", "name", "ref", "attrs"]: return None
        rows = []
        for row in payload.get("elements", []):
            if not isinstance(row, list) or len(row) not in (3, 4) or not isinstance(row[0], str) or not isinstance(row[1], str) or (row[2] is not None and not isinstance(row[2], str)): return None
            item = {"role": row[0], "name": row[1]}
            if row[2] is not None: item["ref"] = row[2]
            if len(row) == 4:
                if not isinstance(row[3], dict) or not row[3]: return None
                item.update(row[3])
            rows.append(item)
        return {**{k: v for k, v in payload.items() if k != "columns"}, "elements": rows}
    def exact_equal(a, b):
        if type(a) is not type(b): return False
        if isinstance(a, dict): return a.keys() == b.keys() and all(exact_equal(a[k], b[k]) for k in a)
        if isinstance(a, list): return len(a) == len(b) and all(exact_equal(x, y) for x, y in zip(a, b))
        return a == b
    value(evaluate(client, read_tab, "document.body.insertAdjacentHTML('beforeend','<button id=compact-act aria-expanded=false onclick=\"window.__cClick=(window.__cClick||0)+1\">Go &quot;x&quot; \\\\ 标题 🦊</button>'); true"))
    value(client.tool("site_notes", {"site": url, "action": "set", "text": "Compact note"}))
    try:
        raw_def = client.tool("page_snapshot", {"tabId": read_tab})["result"]["content"][0]["text"]
        raw_cmp = client.tool("page_snapshot", {"tabId": read_tab, "compact": True})["result"]["content"][0]["text"]
        snap_def, snap_cmp = json.loads(raw_def), json.loads(raw_cmp)
        snap_false = value(client.tool("page_snapshot", {"tabId": read_tab, "compact": False}))
        def_bytes, cmp_bytes = len(raw_def.encode()), len(raw_cmp.encode())
        check("default and compact=false omit columns and match", "columns" not in snap_def and "columns" not in snap_false and exact_equal(snap_def, snap_false))
        check("compact snapshot decodes identically to default", exact_equal(decode_compact(snap_cmp), snap_def))
        check("compact snapshot shrinks multi-row JSON bytes", len(snap_def["elements"]) >= 100 and cmp_bytes < def_bytes * 0.85, (def_bytes, cmp_bytes))
        check("compact preserves no-ref, false state, escaped Unicode, frame, notes, trust, document and omits password",
              any(r[0] == "StaticText" and r[2] is None and len(r) == 3 for r in snap_cmp["elements"])
              and any(r[0] == "button" and '"' in r[1] and '\\' in r[1] and '标题' in r[1] and '🦊' in r[1] and len(r) == 4 and r[3].get("expanded") is False for r in snap_cmp["elements"])
              and any(len(r) == 4 and r[3].get("frame") == 1 for r in snap_cmp["elements"])
              and snap_cmp.get("notes", {}).get("text") == "Compact note"
              and snap_cmp.get("contentTrust") == "untrusted" and snap_cmp.get("document") == snap_def.get("document")
              and "SECRET_FIELD_PW" not in raw_def and "SECRET_FIELD_PW" not in raw_cmp)
        for label, extra in [("interactive", {"interactive": True}), ("query", {"query": "Item 2"}), ("offset", {"interactive": True, "offset": 15})]:
            check(f"compact matches default with {label}",
                  exact_equal(decode_compact(value(client.tool("page_snapshot", {"tabId": read_tab, "compact": True, **extra}))),
                              value(client.tool("page_snapshot", {"tabId": read_tab, **extra}))))
        check("compact rejects non-boolean (-32602)", client.tool("page_snapshot", {"tabId": read_tab, "compact": "true"}).get("error", {}).get("code") == -32602)
        batch_cmp = client.tool("page_batch", {"tabId": read_tab, "steps": [{"tool": "page_snapshot", "arguments": {"compact": True, "interactive": True, "offset": 5}}]})["result"]
        check("page_batch supports compact page_snapshot",
              not batch_cmp["isError"] and exact_equal(decode_compact(json.loads(batch_cmp["content"][0]["text"].removeprefix("1. page_snapshot: "))), value(client.tool("page_snapshot", {"tabId": read_tab, "interactive": True, "offset": 5}))))
        act_ref = next(r[2] for r in snap_cmp["elements"] if r[0] == "button" and "标题" in r[1])
        clicked = value(client.tool("page_click", {"tabId": read_tab, "ref": act_ref}))
        check("real ref from compact snapshot clicks target", value(evaluate(client, read_tab, "window.__cClick"))["result"]["value"] == 1 and "changes" in clicked)
    finally:
        value(client.tool("site_notes", {"site": url, "action": "delete"}))
        value(client.tool("tab_close", {"tabId": read_tab}))
    vp_tab = value(client.tool("tab_open", {"url": url + "/snapshot-viewport", "windowless": True, "width": 800, "height": 500}))["tabId"]
    value(client.tool("page_wait", {"tabId": vp_tab, "url": url + "/snapshot-viewport"}))
    eventually(lambda: value(evaluate(client, vp_tab,
        "Boolean(document.getElementById('vp-same-frame')?.contentDocument?.getElementById('vp-nested-frame')?.contentDocument?.getElementById('nested-vis'))"))["result"]["value"])
    def snap_names(snap):
        return {e["name"] for e in snap["elements"] if e.get("name")}
    def snap_ref(snap, name):
        return next(e["ref"] for e in snap["elements"] if e.get("name") == name)
    full_vp = value(client.tool("page_snapshot", {"tabId": vp_tab}))
    full_vp_false = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": False}))
    check("page_snapshot default and viewport=false keep full-page behavior",
          {"Top Button", "Below Fold", "Far Right", "Offscreen Frame Button", "Frame Bottom Button", "Nested Offscreen"}
          <= snap_names(full_vp)
          and snap_names(full_vp) == snap_names(full_vp_false))
    top_ref_full = snap_ref(full_vp, "Top Button")
    below_ref_full = snap_ref(full_vp, "Below Fold")
    value(evaluate(client, vp_tab, "document.getElementById('vp-top').focus()"))
    vp_initial = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True}))
    vp_initial_names = snap_names(vp_initial)
    vp_initial_json = json.dumps(vp_initial)
    after_state = value(evaluate(client, vp_tab, "({x:window.scrollX,y:window.scrollY,active:document.activeElement?.id})"))["result"]["value"]
    check("viewport snapshot does not scroll or change focus",
          after_state == {"x": 0, "y": 0, "active": "vp-top"}, after_state)
    check("viewport snapshot includes visible, partial, fixed, transformed, and same-origin/nested iframe targets",
          {"Top Button", "Partial Right", "Partial Bottom", "Fixed Action", "Transformed Button",
           "Clip Inside", "Clip Below", "Frame Top Button", "Nested Visible"} <= vp_initial_names,
          sorted(vp_initial_names))
    check("viewport snapshot excludes offscreen, touching-edge, zero-size, offscreen-fixed, and offscreen-iframe targets",
          vp_initial_names.isdisjoint({"Touch Right", "Touch Bottom", "Zero Width", "Zero Height", "Offscreen Fixed",
                                       "Below Fold", "Far Right", "Frame Bottom Button", "Nested Offscreen", "Offscreen Frame Button"}),
          sorted(vp_initial_names))
    check("viewport snapshot preserves cross-site iframe marker without leaking interior",
          any(e.get("role") == "Iframe" and e.get("crossSite") for e in vp_initial["elements"])
          and "CROSS_SITE_SECRET_BTN" not in vp_initial_json)
    check("viewport snapshot preserves privacy for editable values and DOM attributes",
          all(secret not in vp_initial_json for secret in ("SECRET_VP_PW_123", "SECRET_VP_TEXT_456", "SECRET_VP_CE_789", "SECRET_VP_ATTR"))
          and all("value" not in e for e in vp_initial["elements"]))
    check("viewport snapshot keeps stable ref with full snapshot",
          snap_ref(vp_initial, "Top Button") == top_ref_full)
    # Scroll inside nested overflow container: scrolled-above item moves out of main viewport; revealed item stays in.
    value(evaluate(client, vp_tab, "document.getElementById('vp-clip').scrollTop = 260"))
    vp_clip_scrolled = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True}))
    check("nested scroll container updates layout-box positions in viewport snapshot",
          "Clip Below" in snap_names(vp_clip_scrolled) and "Clip Inside" not in snap_names(vp_clip_scrolled),
          sorted(snap_names(vp_clip_scrolled)))
    # Scroll inside same-origin iframe: Frame Bottom Button enters iframe viewport while Frame Top Button leaves.
    value(evaluate(client, vp_tab, "document.getElementById('vp-same-frame').contentWindow.scrollTo(0, 360)"))
    vp_frame_scrolled = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True}))
    check("same-origin iframe scroll updates viewport snapshot",
          "Frame Bottom Button" in snap_names(vp_frame_scrolled)
          and "Frame Top Button" not in snap_names(vp_frame_scrolled),
          sorted(snap_names(vp_frame_scrolled)))
    # Vertical scroll on main page: Below Fold, Offscreen Frame Button, and Fixed Action visible; Top Button gone; ref stays stable.
    value(evaluate(client, vp_tab, "window.scrollTo(0, 1000)"))
    vp_vscroll = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True}))
    vp_vscroll_names = snap_names(vp_vscroll)
    check("vertical scroll updates viewport snapshot and keeps fixed element and stable ref",
          {"Below Fold", "Offscreen Frame Button", "Fixed Action"} <= vp_vscroll_names
          and "Top Button" not in vp_vscroll_names
          and snap_ref(vp_vscroll, "Below Fold") == below_ref_full,
          sorted(vp_vscroll_names))
    # Horizontal scroll: Far Right and Fixed Action visible; Top Button and Cross Site Frame excluded.
    value(evaluate(client, vp_tab, "window.scrollTo(1400, 0)"))
    vp_hscroll = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True}))
    vp_hscroll_names = snap_names(vp_hscroll)
    check("horizontal scroll updates viewport snapshot and excludes offscreen cross-site iframe",
          {"Far Right", "Fixed Action"} <= vp_hscroll_names
          and "Top Button" not in vp_hscroll_names
          and not any(e.get("crossSite") for e in vp_hscroll["elements"]),
          sorted(vp_hscroll_names))
    # Scroll back to top and check Retina DPR=2 alignment + ref stability.
    value(evaluate(client, vp_tab, "window.scrollTo(0, 0)"))
    value(client.tool("page_viewport", {"tabId": vp_tab, "deviceScaleFactor": 2}))
    vp_retina = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True}))
    check("viewport snapshot aligns with CSS pixels at deviceScaleFactor=2 and preserves refs",
          {"Top Button", "Partial Right", "Fixed Action"} <= snap_names(vp_retina)
          and "Below Fold" not in snap_names(vp_retina)
          and "Far Right" not in snap_names(vp_retina)
          and snap_ref(vp_retina, "Top Button") == top_ref_full,
          sorted(snap_names(vp_retina)))
    # Batch and CLI support viewport=true; invalid boolean is rejected.
    batch_vp = client.tool("page_batch", {"tabId": vp_tab, "steps": [{"tool": "page_snapshot", "arguments": {"viewport": True, "interactive": True, "query": "Top Button"}}]})["result"]
    check("page_batch supports page_snapshot viewport=true",
          not batch_vp["isError"] and "Top Button" in batch_vp["content"][0]["text"] and "Below Fold" not in batch_vp["content"][0]["text"],
          batch_vp)
    check("page_snapshot rejects non-boolean viewport (-32602)",
          client.tool("page_snapshot", {"tabId": vp_tab, "viewport": "true"}).get("error", {}).get("code") == -32602)
    cli_vp = subprocess.run([str(executable), "--cli", "--json", "page_snapshot", f"tabId={tab}", "viewport=true", "interactive=true"],
                            env=cli_env, capture_output=True, text=True, timeout=20)
    cli_vp_payload = json.loads(cli_vp.stdout) if cli_vp.stdout.strip() else {}
    cli_vp_elements = cli_vp_payload.get("result", {}).get("elements", [])
    check("CLI page_snapshot works with viewport=true",
          cli_vp.returncode == 0 and cli_vp_payload.get("ok") is True and len(cli_vp_elements) > 0,
          {"rc": cli_vp.returncode, "out": cli_vp.stdout, "err": cli_vp.stderr})
    # Budget + query + offset: 650 offscreen buttons before 4 visible buttons.
    value(client.tool("page_navigate", {"tabId": vp_tab, "url": url + "/snapshot-viewport-budget"}))
    value(client.tool("page_wait", {"tabId": vp_tab, "url": url + "/snapshot-viewport-budget"}))
    full_budget = value(client.tool("page_snapshot", {"tabId": vp_tab, "interactive": True}))
    vp_budget = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True, "interactive": True}))
    vp_query = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True, "interactive": True, "query": "Visible Match"}))
    vp_offset = value(client.tool("page_snapshot", {"tabId": vp_tab, "viewport": True, "interactive": True, "query": "Visible Match", "offset": 1}))
    check("viewport filters before budget, query, and offset",
          full_budget["truncated"] is True
          and vp_budget["truncated"] is False
          and [e["name"] for e in vp_budget["elements"]] == ["Visible Match 1", "Visible Match 2", "Visible Match 3", "Visible Other"]
          and [e["name"] for e in vp_query["elements"]] == ["Visible Match 1", "Visible Match 2", "Visible Match 3"]
          and [e["name"] for e in vp_offset["elements"]] == ["Visible Match 2", "Visible Match 3"],
          {"full_trunc": full_budget["truncated"], "vp": [e["name"] for e in vp_budget["elements"]],
           "q": [e["name"] for e in vp_query["elements"]], "off": [e["name"] for e in vp_offset["elements"]]})
    value(client.tool("tab_close", {"tabId": vp_tab}))
    # AX state surfacing (readonly, invalid, pressed, multiselectable): zero noise on defaults, compact/diff/changes parity.
    ax_tab = value(client.tool("tab_open", {"url": url + "/snapshot-ax-states", "windowless": True}))["tabId"]
    value(client.tool("page_wait", {"tabId": ax_tab, "url": url + "/snapshot-ax-states"}))
    try:
        ax_snap = value(client.tool("page_snapshot", {"tabId": ax_tab}))
        ax_cmp = value(client.tool("page_snapshot", {"tabId": ax_tab, "compact": True}))
        def ax_row(snap, name):
            return next(e for e in snap["elements"] if e.get("name") == name)
        new_ax_keys = {"readonly", "invalid", "pressed", "multiselectable"}
        for default_name in ("Plain Button", "Plain Input", "Valid Email", "Plain Select", "Plain Listbox",
                             "False Multiselect", "Aria Readonly False", "Invalid False"):
            row = ax_row(ax_snap, default_name)
            check(f"AX default element {default_name!r} omits new state keys",
                  new_ax_keys.isdisjoint(row.keys()), row)
        check("AX readonly surfaces true only on readonly inputs, textareas, and aria-readonly=true",
              ax_row(ax_snap, "Readonly Input").get("readonly") is True
              and ax_row(ax_snap, "Readonly Area").get("readonly") is True
              and ax_row(ax_snap, "Aria Readonly Input").get("readonly") is True
              and "readonly" not in ax_row(ax_snap, "Aria Readonly False"),
              {n: ax_row(ax_snap, n) for n in ("Readonly Input", "Readonly Area", "Aria Readonly Input", "Aria Readonly False")})
        check("AX invalid surfaces true and native HTML5 :invalid while omitting false",
              ax_row(ax_snap, "Invalid True").get("invalid") == "true"
              # Chromium currently collapses aria-invalid="grammar"/"spelling" to "true" over CDP;
              # accept either so future Chromium versions emitting spec tokens directly still pass.
              and ax_row(ax_snap, "Invalid Grammar").get("invalid") in ("true", "grammar")
              and ax_row(ax_snap, "Invalid Spelling").get("invalid") in ("true", "spelling")
              and ax_row(ax_snap, "Native Invalid Email").get("invalid") == "true"
              and "invalid" not in ax_row(ax_snap, "Invalid False")
              and "invalid" not in ax_row(ax_snap, "Valid Email"),
              {n: ax_row(ax_snap, n) for n in ("Invalid True", "Invalid Grammar", "Invalid Spelling", "Native Invalid Email", "Invalid False", "Valid Email")})
        check("AX pressed surfaces toggle tristate while ordinary buttons omit pressed",
              ax_row(ax_snap, "Toggle Off").get("pressed") == "false"
              and ax_row(ax_snap, "Toggle On").get("pressed") == "true"
              and ax_row(ax_snap, "Toggle Mixed").get("pressed") == "mixed"
              and "pressed" not in ax_row(ax_snap, "Plain Button"),
              {n: ax_row(ax_snap, n) for n in ("Toggle Off", "Toggle On", "Toggle Mixed", "Plain Button")})
        check("AX multiselectable surfaces true on select[multiple] and aria-multiselectable=true only",
              ax_row(ax_snap, "Multi Select").get("multiselectable") is True
              and ax_row(ax_snap, "Multi Listbox").get("multiselectable") is True
              and "multiselectable" not in ax_row(ax_snap, "Plain Select")
              and "multiselectable" not in ax_row(ax_snap, "Plain Listbox")
              and "multiselectable" not in ax_row(ax_snap, "False Multiselect"),
              {n: ax_row(ax_snap, n) for n in ("Multi Select", "Multi Listbox", "Plain Select", "Plain Listbox", "False Multiselect")})
        check("AX new states preserve exact compact=true round-trip parity",
              exact_equal(decode_compact(ax_cmp), ax_snap),
              {"cmp_sample": ax_cmp["elements"][:5], "def_sample": ax_snap["elements"][:5]})
        toggle_ref = ax_row(ax_snap, "Toggle Off")["ref"]
        ax_base_id = ax_snap["snapshotId"]
        click_toggle = value(client.tool("page_click", {"tabId": ax_tab, "ref": toggle_ref}))
        changed_lines = click_toggle.get("changes", {}).get("changed", [])
        check("AX action changes diff reports pressed=false -> pressed=true",
              any("pressed=true" in line and "was [pressed=false]" in line for line in changed_lines),
              click_toggle.get("changes"))
        value(evaluate(client, ax_tab, "document.getElementById('ax-plain-input').setAttribute('aria-invalid', 'grammar'); document.getElementById('ax-ro-aria').removeAttribute('aria-readonly'); true"))
        ax_delta = value(client.tool("page_snapshot", {"tabId": ax_tab, "since": ax_base_id}))
        ax_changed = {e["name"]: e for e in ax_delta.get("changed", [])}
        check("AX since diff reports transitions and previous values for pressed, invalid, and readonly",
              ax_delta.get("diffFallback") is None
              and ax_changed.get("Toggle Off", {}).get("pressed") == "true"
              and ax_changed.get("Toggle Off", {}).get("previous", {}).get("pressed") == "false"
              and ax_changed.get("Plain Input", {}).get("invalid") in ("true", "grammar")
              and "invalid" in ax_changed.get("Plain Input", {}).get("previous", {})
              and ax_changed.get("Plain Input", {}).get("previous", {}).get("invalid") is None
              and "readonly" not in ax_changed.get("Aria Readonly Input", {})
              and ax_changed.get("Aria Readonly Input", {}).get("previous", {}).get("readonly") is True,
              ax_delta)
    finally:
        value(client.tool("tab_close", {"tabId": ax_tab}))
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
    # One answer, by the ping's id: Cra reads the ping before it refuses, however late it comes (MCPConnection.admit).
    refused = [json.loads(line) for line in excess.stdout.splitlines()]
    check("33rd client is refused", excess.returncode != 0 and [(r.get("id"), r.get("error", {}).get("code")) for r in refused] == [(1, -32001)], excess)
    # Full, Cra asks the agents quiet for 15 minutes for their places (#459), and only as many as it takes to have a
    # quarter free. This client keeps its place, with the pages it opened.
    held = value(client.tool("tab_open", {"url": url + "/regression", "windowless": True}))["tabId"]
    asked = "32 agents connected, asked 9 quiet ones for their places"
    command("cra://debug?mcpQuiet=600")
    check("nobody quiet for less than 15 minutes is asked", peers[0].call("ping")["result"] == {}
          and asked not in (profile / "cra.log").read_text())
    command("cra://debug?mcpQuiet=901")
    eventually(lambda: asked in (profile / "cra.log").read_text())
    newcomer = Client()
    check("a full Cra makes room for a new agent", isinstance(tabs(newcomer), list))
    check("the agents that gave their place back still work", all(peer.call("ping")["result"] == {} for peer in peers)
          and isinstance(tabs(peers[0]), list))
    check("an agent with a page open kept its place", value(client.tool("page_read", {"tabId": held}))["url"] == url + "/regression")
    value(client.tool("tab_close", {"tabId": held}))
    newcomer.close()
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
    def cra_pids():
        return set(subprocess.run(["pgrep", "-f", str(executable)], capture_output=True, text=True).stdout.split())

    def doctor(*words, data_dir=profile):
        env = dict(os.environ, CRA_DATA_DIR=str(data_dir))
        env.pop("CRA_SESSION", None)
        return subprocess.run([str(executable), "--cli", *words], env=env, capture_output=True, text=True, timeout=15)

    process.kill()
    process.wait(timeout=10)
    # The bridge outlives Cra (#2567): it says that Cra is gone and waits for the agent's next tool call.
    said = b""
    while b"Cra closed the connection" not in said:
        assert select.select([client.proc.stderr], [], [], 15)[0], f"the bridge didn't notice the crash: {said}"
        piece = os.read(client.proc.stderr.fileno(), 65536)
        assert piece, f"the bridge ended with Cra: {said}"
        said += piece
    check("browser crash leaves the client's bridge running", client.proc.poll() is None)
    client.close()
    pids_after_crash = cra_pids()
    doc_stale = doctor("doctor", "--mcp")
    check("doctor --mcp leaves stale socket untouched and never launches Cra",
          doc_stale.returncode == 3 and not doc_stale.stdout and socket_path.exists()
          and cra_pids() == pids_after_crash and str(profile) not in doc_stale.stderr
          and ("disabled" in doc_stale.stderr or "not_running" in doc_stale.stderr), doc_stale)
    launch(True)
    doc_live = doctor("doctor", "--mcp")
    check("doctor --mcp passes preflight on running isolated Cra",
          doc_live.returncode == 0 and "preflight_passed" in doc_live.stdout and not doc_live.stderr
          and str(profile) not in doc_live.stdout and "reachable" not in doc_live.stdout.lower(), doc_live)
    doc_live_json = doctor("--json", "doctor", "--mcp")
    doc_live_payload = json.loads(doc_live_json.stdout)
    check("--json doctor --mcp returns passive preflight envelope on running Cra",
          doc_live_json.returncode == 0 and doc_live_payload["ok"] is True
          and doc_live_payload["result"]["status"] == "preflight_passed"
          and doc_live_payload["result"]["passiveOnly"] is True
          and "live_connection" in doc_live_payload["result"]["notChecked"]
          and "live_client_count" in doc_live_payload["result"]["notChecked"]
          and "reachable" not in doc_live_payload["result"]
          and str(profile) not in doc_live_json.stdout, doc_live_json)
    client = Client()
    check("restart recovers stale socket", client.call("ping")["result"] == {})
    client.close()
    quit_browser()
    check("clean shutdown removes socket", not socket_path.exists())
    launch(False)
    check("restart disabled stays unreachable", not socket_path.exists())
    doc_off = doctor("doctor", "--mcp")
    check("doctor --mcp reports disabled or no_socket when isolated Cra runs without MCP",
          doc_off.returncode == 3 and not doc_off.stdout and str(profile) not in doc_off.stderr
          and ("disabled" in doc_off.stderr or "no_socket" in doc_off.stderr), doc_off)
    quit_browser()

    # Stopped-app passive doctor checks: never launches Cra, never creates CRA_DATA_DIR, never connects to fake endpoints.
    pids_stopped = cra_pids()
    missing_dir = folder / "never-created"
    doc_missing = doctor("doctor", "--mcp", data_dir=missing_dir)
    check("doctor --mcp does not launch Cra or create a missing CRA_DATA_DIR",
          doc_missing.returncode == 3 and not missing_dir.exists() and cra_pids() == pids_stopped
          and str(missing_dir) not in doc_missing.stderr, doc_missing)

    fake_dir = folder / "fake-endpoint"
    fake_dir.mkdir(mode=0o700)
    secret_marker = "secret-agent-token-path"
    (fake_dir / "mcp.json").write_text(json.dumps({
        "allowsScripts": True, "approvesAgents": True,
        "agents": [{"id": f"x|path:/Users/{secret_marker}/bin/tool", "name": "SecretTool", "via": "Term", "allowed": True, "decided": "2026-01-01T00:00:00Z"}]
    }))
    fake_sock = socket.socket(socket.AF_UNIX)
    fake_sock.bind(str(fake_dir / "mcp.sock"))
    fake_sock.listen(1)
    fake_sock.setblocking(False)
    try:
        doc_fake = doctor("--json", "doctor", "--mcp", data_dir=fake_dir)
        fake_payload = json.loads(doc_fake.stdout)
        accepted_fake = False
        try:
            conn, _ = fake_sock.accept()
            conn.close()
            accepted_fake = True
        except BlockingIOError:
            pass
        check("doctor --mcp makes zero connections to fake listener, keeps socket, and leaks no secrets",
              doc_fake.returncode == 3 and fake_payload["ok"] is False and fake_payload["code"] == "unreachable"
              and not accepted_fake and (fake_dir / "mcp.sock").exists() and cra_pids() == pids_stopped
              and str(fake_dir) not in doc_fake.stdout and secret_marker not in doc_fake.stdout
              and "approvesAgents" not in doc_fake.stdout, doc_fake)
    finally:
        fake_sock.close()
        os.unlink(fake_dir / "mcp.sock")

    (fake_dir / "mcp.sock").write_text("fake file")
    doc_reg = doctor("doctor", "--mcp", data_dir=fake_dir)
    check("doctor --mcp flags regular file at mcp.sock without touching it",
          doc_reg.returncode == 3 and "invalid_endpoint" in doc_reg.stderr
          and (fake_dir / "mcp.sock").read_text() == "fake file" and cra_pids() == pids_stopped, doc_reg)
    os.unlink(fake_dir / "mcp.sock")

    os.symlink("/tmp/other.sock", fake_dir / "mcp.sock")
    doc_sym = doctor("doctor", "--mcp", data_dir=fake_dir)
    check("doctor --mcp flags symlink at mcp.sock without touching it",
          doc_sym.returncode == 3 and "invalid_endpoint" in doc_sym.stderr
          and os.path.islink(fake_dir / "mcp.sock") and cra_pids() == pids_stopped, doc_sym)
    os.unlink(fake_dir / "mcp.sock")

    doc_long = doctor("doctor", "--mcp", data_dir="/tmp/" + "x" * 110)
    check("doctor --mcp flags overlong CRA_DATA_DIR without launching Cra",
          doc_long.returncode == 3 and "path_too_long" in doc_long.stderr
          and "xxxxxxxxxx" not in doc_long.stderr and cra_pids() == pids_stopped, doc_long)

    os.chmod(fake_dir, 0o777)
    doc_perm = doctor("doctor", "--mcp", data_dir=fake_dir)
    os.chmod(fake_dir, 0o700)
    check("doctor --mcp flags world-writable data folder without launching Cra",
          doc_perm.returncode == 3 and "permission_denied" in doc_perm.stderr and cra_pids() == pids_stopped, doc_perm)

    doc_bad = doctor("--json", "doctor", "--bad", data_dir=missing_dir)
    check("doctor rejects invalid arguments with exit 2 without launching Cra",
          doc_bad.returncode == 2 and json.loads(doc_bad.stdout)["code"] == "usage" and cra_pids() == pids_stopped, doc_bad)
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
    batch_step_release.set()
    batch_wake_release.set()
    for client in clients:
        if client.proc.poll() is None:
            client.proc.terminate()
            client.proc.wait(timeout=5)
    quit_browser()
    http.shutdown()
    log.close()
