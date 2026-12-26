#!/usr/bin/env python3
"""Real-app MCP checks for an agent using Cra as it is: hidden tabs, rich editors, frames,
shadow DOM, any key and mouse button, dialogs and the console. Uses a temporary profile and
two localhost servers (two sites), and keeps Cra behind other apps (CRA_TEST_BACKGROUND)."""
import argparse
import base64
import ctypes
import http.server
import json
import os
from pathlib import Path
import sys
import plistlib
import shutil
import socket
import struct
import subprocess
import tempfile
import threading
import time

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/CraDev.app")
options = parser.parse_args()
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    executable = app / "Contents/MacOS" / plistlib.load(file)["CFBundleExecutable"]
# Short: a Unix socket path holds at most 104 bytes.
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-agent-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
def current_launcher():
    buf = ctypes.create_string_buffer(4096)
    libproc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
    if libproc.proc_pidpath(os.getpid(), buf, len(buf)) > 0:
        path = buf.value.decode("utf-8", "replace")
    else:
        path = os.path.realpath(sys.executable)
    cs = subprocess.run(["codesign", "-dv", path], capture_output=True, text=True).stderr
    team = None
    for line in cs.splitlines():
        if line.startswith("TeamIdentifier=") and "not set" not in line:
            team = line.split("=", 1)[1].strip()
            break
    return path, (f"team:{team}" if team else f"path:{path}")

launcher_path, launcher_signer = current_launcher()
mcp_json = profile / "mcp.json"
mcp_json.write_text(json.dumps({
    "agents": [{
        "id": f"preapproved-agent|{launcher_signer}",
        "name": "preapproved-agent",
        "via": "",
        "allowed": True,
        "decided": "2026-11-21T14:56:36Z",
    }]
}))
commands = folder / "commands"
commands.touch()
socket_path = profile / "mcp.sock"
fixtures = Path(__file__).parent / "Fixtures/MCP"
checks = []
mock_hold_entered = threading.Event()
mock_hold_release = threading.Event()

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
        path = self.path.split("?")[0]
        if path == "/api/headers-echo":
            req_headers = {k.lower(): v for k, v in self.headers.items()}
            payload = json.dumps({"headers": req_headers}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("X-Origin-Resp", "original")
            self.send_header("X-Custom-Secret", "hdr_test_secret")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        if path == "/api/binary":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("X-Custom-Secret", "bin_hdr_secret")
            self.end_headers()
            self.wfile.write(b"\x89PNG\r\n\x1a\n\x00\x01\x02\xff")
            return
        if path == "/api/net-ok":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"ok":true}')
            return
        if path == "/api/net-redir-ok":
            self.send_response(302)
            self.send_header("Location", "/api/net-ok?from=redir&token=redir_ok_sec")
            self.end_headers()
            return
        if path == "/api/net-redir-only":
            self.send_response(302)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if path == "/api/net-404":
            self.send_response(404)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"error":"not_found"}')
            return
        if path == "/api/net-redir-404":
            self.send_response(302)
            self.send_header("Location", "/api/net-404?from=redir&token=redir_404_sec")
            self.end_headers()
            return
        if path == "/api/net-fail":
            self.close_connection = True
            return
        if path == "/changes-reload":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Changes reload</title>'
                b'<button id="noop">Stay</button>'
                b'<button id="reload" onclick="location.reload()">Reload</button>'
            )
            return
        if path == "/changes-truncated":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            buttons = "".join(f"<button>B{i}</button>" for i in range(1, 651))
            self.wfile.write(
                (f'<!doctype html><meta charset="utf-8"><title>Changes truncated</title>'
                 f'<div id="list"><button id="prepend">Prepend</button>{buttons}</div>'
                 f'<script>document.getElementById("prepend").addEventListener("click",()=>{{'
                 f'const b=document.createElement("button");b.textContent="Inserted";'
                 f'document.getElementById("list").prepend(b);}});</script>').encode("utf-8")
            )
            return
        if path == "/mock.html":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Mock targets</title>'
                b'<button id="mock-fetch-live">Fetch mock-live</button>'
                b'<button id="mock-fetch-unmocked">Fetch mock-unmocked</button>'
                b'<button id="mock-post-submit">Post mock-submit</button>'
                b'<div id="mock-out">idle</div>'
                b'<script>'
                b'const mockOut=document.getElementById("mock-out");'
                b'document.getElementById("mock-fetch-live").addEventListener("click",async()=>{'
                b'try{const r=await fetch("/api/mock-live");const t=await r.text();'
                b'mockOut.textContent=`GET:${r.status}:${r.headers.get("content-type")||""}:${r.headers.get("x-mock")||""}:${t}`;'
                b'}catch(e){mockOut.textContent="ERR:"+(e&&e.message||String(e));}});'
                b'document.getElementById("mock-fetch-unmocked").addEventListener("click",async()=>{'
                b'try{const r=await fetch("/api/mock-unmocked");mockOut.textContent=`UNMOCKED:${r.status}:${await r.text()}`;'
                b'}catch(e){mockOut.textContent="UNMOCKED-ERR:"+(e&&e.message||String(e));}});'
                b'document.getElementById("mock-post-submit").addEventListener("click",async()=>{'
                b'try{const r=await fetch("/api/mock-submit",{method:"POST",body:"ok"});mockOut.textContent=`POST:${r.status}:${await r.text()}`;'
                b'}catch(e){mockOut.textContent="POST-ERR:"+(e&&e.message||String(e));}});'
                b'</script>'
            )
            return
        if path == "/api/mock-live":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"source":"server","mode":"live"}')
            return
        if path == "/api/mock-unmocked":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"source":"server","mode":"unmocked"}')
            return
        if path == "/api/mock/exact":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"source":"server","exact":true}')
            return
        if path == "/api/mock/other":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"source":"server","other":true}')
            return
        if path == "/slow-hold":
            mock_hold_entered.set()
            mock_hold_release.wait(timeout=15)
            try:
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(b'{"source":"server","held":true}')
            except OSError:
                pass
            return
        if path == "/pre-capture-redirect":
            self.send_response(302)
            self.send_header("Location", "/pre-capture-page?token=redir_secret&ok=1")
            self.send_header("Set-Cookie", "pre_cap=redir_cookie_secret; HttpOnly")
            self.end_headers()
            return
        if path == "/pre-capture-page":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
                b'<title>Pre-capture</title>'
                b'<script>window.loadSize=[innerWidth,innerHeight];</script>'
                b'<div id="sub-status">loading</div>'
                b'<script src="/pre-capture-sub.js?apiKey=sub_secret"></script>'
            )
            return
        if path == "/pre-capture-sub.js":
            self.send_response(200)
            self.send_header("Content-Type", "application/javascript; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b"fetch('/pre-capture-data.json?secret=fetch_secret')"
                b".then(r=>r.json())"
                b".then(d=>{window.subData=d;const e=document.getElementById('sub-status');if(e)e.textContent='sub-loaded';});"
            )
            return
        if path == "/pre-capture-data.json":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({
                "statusCode": 200,
                "password": "json_pw_secret",
                "token": "json_tok_secret",
                "message": "hello-pre-capture",
            }).encode())
            return
        if path == "/pre-capture-nav-2":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Nav 2</title>'
                b'<div id="sub-status">loading</div>'
                b'<script src="/pre-capture-sub.js?token=nav2_sub_secret"></script>'
            )
            return
        if path == "/popup-launcher":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Popup launcher</title>'
                b'<button id="btn-open" onclick="window._openedPopup=window.open(\'/popup-target?from=open\',\'_blank\')">Open</button>'
                b'<button id="btn-popup" onclick="window.open(\'/popup-target?from=popup\',\'_blank\',\'width=600,height=400\')">Popup</button>'
                b'<a id="link-blank" href="/popup-target?from=blank" target="_blank">Blank</a>'
                b'<button id="btn-focus" onclick="window.focus()">Focus self</button>'
                b'<button id="btn-focus-popup" onclick="window._openedPopup && window._openedPopup.focus()">Focus popup</button>'
            )
            return
        if path == "/popup-target":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(b'<!doctype html><meta charset="utf-8"><title>Popup target</title><p>Target</p>')
            return
        if path == "/pre-capture-nav-3":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(b'<!doctype html><meta charset="utf-8"><title>Nav 3</title><p id="nav3">Third load</p>')
            return
        if path == "/native-screenshot":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Native screenshot</title>'
                b'<style>html,body{margin:0;padding:0;background:#fff}'
                b'#native-card{position:fixed;left:40px;top:40px;width:200px;height:120px;background:#2563eb}'
                b'#native-btn{position:fixed;left:420px;top:240px;width:160px;height:80px;background:#00a86b;color:#fff;border:0}</style>'
                b'<div id="native-card"></div>'
                b'<button id="native-btn" onclick="window.nativeClicked=(window.nativeClicked||0)+1">Click</button>'
            )
            return
        if path == "/native-clipped":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Native clipped</title>'
                b'<style>html,body{margin:0;padding:0;background:#fff;width:400px;height:820px;position:relative}'
                b'#clip-vp-btn{position:absolute;left:200px;top:140px;width:120px;height:60px;background:#00a86b;color:#fff;border:0}'
                b'#tall-below-fold{position:absolute;left:40px;top:360px;width:180px;height:420px;background:#e11d48;color:#fff;border:0}'
                b'#tall-below-ref{position:absolute;left:240px;top:380px;width:140px;height:360px;background:#2563eb;color:#fff;border:0}</style>'
                b'<button id="clip-vp-btn" onclick="window.clipVpClicked=(window.clipVpClicked||0)+1">VP Button</button>'
                b'<div id="tall-below-fold"></div>'
                b'<button id="tall-below-ref">Beyond Fold Ref</button>'
            )
            return
        if path == "/native-oversize-pixels":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Oversize pixels</title>'
                b'<style>html,body{margin:0;padding:0}#giant{width:9000px;height:500px;background:#111}</style>'
                b'<div id="giant"></div>'
            )
            return
        if path == "/native-oversize-payload":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8"><title>Oversize payload</title>'
                b'<style>html,body{margin:0;padding:0}canvas{display:block;width:600px;height:500px}</style>'
                b'<canvas id="noise" width="1200" height="1000"></canvas>'
                b'<script>'
                b'const c=document.getElementById("noise"),x=c.getContext("2d"),img=x.createImageData(1200,1000),d=img.data;'
                b'let s=0x12345678;'
                b'for(let i=0;i<d.length;i+=4){s^=s<<13;s^=s>>>17;s^=s<<5;d[i]=s&255;d[i+1]=(s>>>8)&255;d[i+2]=(s>>>16)&255;d[i+3]=255;}'
                b'x.putImageData(img,0,0);window.noiseReady=true;'
                b'</script>'
            )
            return
        if path in ("/snapshot-bytes", "/snapshot-elements"):
            count, label = (300, "Long button label " * 27) if path == "/snapshot-bytes" else (601, "B")
            buttons = "".join(f"<button>{i} {label}</button>" for i in range(count))
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(f"<!doctype html>{buttons}".encode())
            return
        if path == "/snapshot-subtree-frame":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b'<!doctype html><meta charset="utf-8">'
                b'<section aria-label="Frame Panel"><button>Frame Panel Action</button><p>Frame panel text</p></section>'
                b'<section aria-label="Frame Outside"><button>Frame Outside Action</button></section>'
            )
            return
        if path == "/snapshot-subtree":
            noise = "".join(f"<button>Noise {i}</button>" for i in range(620))
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write((
                '<!doctype html><meta charset="utf-8"><title>Subtree</title>'
                '<section aria-label="Region A">'
                '<div><button id="a-btn" onclick="window.aClicked=(window.aClicked||0)+1">Shared Label</button></div>'
                '<p>Alpha text</p>'
                '<label>Secret Field <input id="secret-in" type="text" value="subtree-secret-marker"></label>'
                '<div id="secret-ce" role="textbox" aria-label="Secret Editor" contenteditable="true">ce-secret-marker</div>'
                '</section>'
                '<section aria-label="Region B"><button id="b-btn" onclick="window.bClicked=(window.bClicked||0)+1">Shared Label</button><p>Beta text</p></section>'
                '<section id="ephemeral" aria-label="Ephemeral Region"><button>Gone Soon</button></section>'
                '<section id="hideable" aria-label="Hideable Region"><button>Hide Soon</button></section>'
                '<section id="shadow-region" aria-label="Shadow Host Region"></section>'
                '<section aria-label="Frame Wrapper"><iframe title="Subtree Frame" src="/snapshot-subtree-frame"></iframe></section>'
                + noise +
                '<section aria-label="Tail Target"><button>Tail Action</button><p>Tail text</p></section>'
                '<script>'
                'const host = document.getElementById("shadow-region");'
                'const sr = host.attachShadow({mode: "open"});'
                'sr.innerHTML = `<section aria-label="Shadow Inner"><button>Shadow Inner Button</button></section><button>Shadow Sibling Button</button>`;'
                '</script>'
            ).encode())
            return
        name = path.lstrip("/") or "agent.html"
        page = fixtures / name
        if not page.is_file():
            self.send_response(404); self.end_headers(); return
        self.send_response(200)
        ctype = "text/css; charset=utf-8" if name.endswith(".css") else "text/html; charset=utf-8"
        self.send_header("Content-Type", ctype)
        self.end_headers()
        self.wfile.write(page.read_bytes())
    def do_POST(self):
        path = self.path.split("?")[0]
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length)
        if path == "/prg-submit":
            self.send_response(302)
            self.send_header("Location", "/index.html?prg=done&code=oauthsecret&page=1")
            self.send_header("Set-Cookie", "sid=prg_cookie_secret; HttpOnly")
            self.end_headers()
            return
        if path == "/api/detail":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Access-Control-Allow-Credentials", "true")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Set-Cookie", "sid=server_cookie_secret; HttpOnly")
            self.send_header("X-Custom-Secret", "resp_hdr_secret")
            self.send_header("Link", f'<{url}/items?page=3&token=link_secret>; rel="next"')
            self.end_headers()
            self.wfile.write(json.dumps({
                "statusCode": 200,
                "primaryKey": "pk_resp",
                "state": "active",
                "password": "resp_pw_secret",
                "accessToken": "resp_access_tok",
                "echoBytes": len(body),
            }).encode())
            return
        if path == "/api/large-post":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({
                "received": len(body),
                "ok": True,
                "token": "resp_large_tok_secret",
            }).encode())
            return
        if path == "/api/net-500":
            self.send_response(500)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"error":"server_error"}')
            return
        if path == "/api/mock-submit":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"source": "server", "submitted": True, "bytes": len(body)}).encode())
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"ok":true}')
    def log_message(self, *args):
        pass

servers = [http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture) for _ in range(2)]
for server in servers:
    threading.Thread(target=server.serve_forever, daemon=True).start()
url = "http://127.0.0.1:" + str(servers[0].server_port)
other_site = servers[1].server_port  # served as localhost: another site, so another process

environment = dict(os.environ, CRA_DATA_DIR=str(profile), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1")
log = (folder / "browser.log").open("ab")
process = subprocess.Popen([str(executable), "-mcpEnabled", "YES", "-mcpAllowsScripts", "YES"], env=environment, stdout=log, stderr=log)

def listening():
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.connect(str(socket_path))
        return True
    except OSError:
        return False

class Client:
    def __init__(self, name="cra-agent"):
        self.proc = subprocess.Popen([str(executable), "--mcp", str(socket_path)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.next_id = 0
        assert "result" in self.call("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": name, "version": "1"}})
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()
    def call(self, method, params=None):
        self.next_id += 1
        message = {"jsonrpc": "2.0", "id": self.next_id, "method": method}
        if params is not None:
            message["params"] = params
        self.proc.stdin.write(json.dumps(message).encode() + b"\n")
        self.proc.stdin.flush()
        return json.loads(self.proc.stdout.readline())
    def tool(self, tool_name, /, **arguments):
        started = time.monotonic()
        response = self.call("tools/call", {"name": tool_name, "arguments": arguments})
        response["seconds"] = time.monotonic() - started
        return response
    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=10)

def value(response):
    assert "result" in response and not response["result"]["isError"], response
    return json.loads(response["result"]["content"][0]["text"])

def failure(response):
    return response.get("error", {}).get("message") or (response["result"]["isError"] and response["result"]["content"][0]["text"])

def activations():
    """How often Cra asked to come to the front while in the background (the test copy refuses)."""
    label = "a" + str(time.monotonic_ns())
    with commands.open("a") as file:
        file.write("cra://debug?activations=" + label + "\n")
    line = eventually(lambda: next((l for l in (folder / "browser.log").read_text(errors="replace").splitlines() if "activations " + label + ":" in l), None))
    if "active=1" in line:
        return None  # Cra is the active app already (nothing else is in front): requests aren't counted
    return int(line.rsplit("background=", 1)[1].split()[0])

def activation_check(name, condition_from, before):
    """An activation check, skipped when Cra was or became the active app and couldn't count."""
    after = activations()
    if before is None or after is None:
        print("SKIP " + name + " (the test copy is the active app; nothing else is in front)", flush=True)
        return
    check(name, condition_from(before, after))

def command(line):
    with commands.open("a") as file:
        file.write(line + "\n")

def window_titles():
    script = ("import CoreGraphics; let l = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as! [[String: Any]]; "
              "for w in l where (w[kCGWindowOwnerPID as String] as? Int32) == " + str(process.pid) + " { print(w[kCGWindowName as String] as? String ?? \"\") }")
    return subprocess.run(["swift", "-e", script], capture_output=True, text=True).stdout

def saved_agent(name):
    if not mcp_json.is_file():
        return None
    try:
        entries = json.loads(mcp_json.read_text()).get("agents", [])
    except json.JSONDecodeError:
        return None
    return next((a for a in entries if a.get("name") == name), None)

try:
    eventually(listening, timeout=30)
    preapproved = Client("preapproved-agent")
    check("a legacy entry without metadata connects and backfills path",
          not preapproved.tool("tabs_list")["result"]["isError"]
          and eventually(lambda: (saved_agent("preapproved-agent") or {}).get("path") == launcher_path)
          and (saved_agent("preapproved-agent") or {}).get("signingID") != "-")
    preapproved.close()

    client = Client()
    # A new agent gets nothing until the user allows it; Cra asks once and remembers.
    asked = client.tool("tabs_list")
    check("a new agent waits for the user's answer", "asking the user to allow cra-agent" in failure(asked))
    check("Cra asks the user", eventually(lambda: "Let \u201ccra-agent\u201d use Cra?" in window_titles(), timeout=20))
    command("cra://debug?mcpAnswer=allow")
    eventually(lambda: not client.tool("tabs_list")["result"]["isError"])
    check("approving an agent persists launcher path without '-' signingID",
          eventually(lambda: (saved_agent("cra-agent") or {}).get("path") == launcher_path)
          and (saved_agent("cra-agent") or {}).get("signingID") != "-")
    client.close()
    client = Client()
    check("an allowed agent is remembered", not client.tool("tabs_list")["result"]["isError"])
    stranger = Client("other-agent")
    asked_stranger = stranger.tool("tabs_list")
    check("a different agent waits for a decision", "asking the user to allow other-agent" in failure(asked_stranger))
    eventually(lambda: "other-agent" in window_titles(), timeout=20)
    command("cra://debug?mcpAnswer=deny")
    check("refusing an agent closes its connection", eventually(lambda: stranger.proc.poll() is not None))
    check("refusing an agent persists launcher path",
          eventually(lambda: (saved_agent("other-agent") or {}).get("path") == launcher_path))
    stranger = Client("other-agent")
    check("a refused agent is refused again", "didn't allow other-agent" in failure(stranger.tool("tabs_list")))
    stranger.close()
    command("cra://debug?mcpApprovesAgents=on")
    eventually(lambda: mcp_json.is_file() and json.loads(mcp_json.read_text()).get("approvesAgents") is True)
    auto = Client("auto-agent")
    check("auto-approval allows an unknown agent without asking", not auto.tool("tabs_list")["result"]["isError"])
    saved_names = [a["name"] for a in json.loads(mcp_json.read_text()).get("agents", [])]
    check("auto-approval does not save an approval for the agent", "auto-agent" not in saved_names, saved_names)
    refused = Client("other-agent")
    check("auto-approval still blocks an explicitly refused agent", "didn't allow other-agent" in failure(refused.tool("tabs_list")))
    refused.close()
    command("cra://debug?mcpApprovesAgents=off")
    eventually(lambda: json.loads(mcp_json.read_text()).get("approvesAgents") is False)
    check("turning auto-approval off asks an unsaved agent again", "asking the user to allow auto-agent" in failure(auto.tool("tabs_list")))
    eventually(lambda: "auto-agent" in window_titles(), timeout=20)
    command("cra://debug?mcpAnswer=deny")
    check("dismissing the re-prompted agent closes its connection", eventually(lambda: auto.proc.poll() is not None))

    advertised = client.call("tools/list")["result"]["tools"]
    check("40 tools advertised (history off)", len(advertised) == 40 and any(t["name"] == "page_mock" for t in advertised) and any(t["name"] == "tab_handoff" for t in advertised) and any(t["name"] == "browser_headers" for t in advertised), [tool["name"] for tool in advertised])
    command("cra://debug?mcpScripts=off")
    eventually(lambda: len(client.call("tools/list")["result"]["tools"]) == 37)
    off_names = [t["name"] for t in client.call("tools/list")["result"]["tools"]]
    check("script-gated tools are off unless the user turns scripts on",
          "page_evaluate" not in off_names and "page_mock" not in off_names and "browser_headers" not in off_names
          and "page_evaluate is off" in failure(client.tool("page_evaluate", tabId="x", expression="1"))
          and "page_mock is off" in failure(client.tool("page_mock", tabId="x", action="list"))
          and "browser_headers is off" in failure(client.tool("browser_headers", action="list")))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: len(client.call("tools/list")["result"]["tools"]) == 40)
    def js(tab, expression):
        return value(client.tool("page_evaluate", tabId=tab, expression=expression))["result"].get("value")
    def events(tab):
        return js(tab, "window.events || []")

    # The user's tab is on screen; the agent opens its own in the background.
    before = activations()
    user_tab = value(client.tool("tab_open", url=url + "/index.html", select=True))["tabId"]
    tab = value(client.tool("tab_open", url=url + "/agent.html?cross=" + str(other_site)))["tabId"]
    activation_check("tab_open never asks to bring Cra forward", lambda b, a: a == b, before)
    value(client.tool("page_wait", tabId=tab, text="Bottom button"))
    listed = {t["id"]: t for t in value(client.tool("tabs_list"))}
    check("agent tab opens unselected in the today list", not listed[tab].get("selected") and listed[tab]["section"] == "today" and listed[tab]["space"])
    check("tabs_list marks the user's tab active", listed[user_tab].get("active") is True and listed[user_tab].get("selected") is True)
    search_tool = next(tool for tool in client.call("tools/list")["result"]["tools"] if tool["name"] == "tabs_search")
    check("tabs_search is marked read-only", search_tool["annotations"]["readOnlyHint"] and not search_tool["annotations"]["destructiveHint"])
    search = value(client.tool("tabs_search", query="agent cross", space=listed[tab]["space"].upper(), section="today"))
    check("tabs_search matches all title and URL words with sidebar filters", search["count"] == 1 and search["tabs"][0]["id"] == tab)
    limited = value(client.tool("tabs_search", query="127.0.0.1", limit=1))
    check("tabs_search reports truncated matches", limited["count"] > 1 and limited["returned"] == 1 and limited["truncated"])
    check("a hidden tab works as a focused visible page", js(tab, "document.visibilityState + document.hasFocus()") == "visibletrue")
    refused_visible_split = failure(client.tool("tab_open", url=url + "/index.html?split-visible-refused", splitWith=user_tab))
    check("splitWith refuses to reshape a visible tab unless select=true", "select=true" in refused_visible_split)
    split_anchor = value(client.tool("tab_open", url=url + "/agent.html?split-anchor"))["tabId"]
    value(client.tool("page_wait", tabId=split_anchor, text="Bottom button"))
    value(client.tool("tab_show", tabId=split_anchor))
    split_open = value(client.tool("tab_open", url=url + "/index.html?split=1", splitWith=split_anchor, select=True))
    split_tab = split_open["tabId"]
    check("tab_open adds and selects a pane beside the requested tab", split_open["selected"] and split_open["splitId"]
          and set(split_open["paneTabIds"]) == {split_anchor, split_tab})
    split_rows = {t["id"]: t for t in value(client.tool("tabs_list"))}
    check("tabs_list identifies split membership and pane order", split_rows[split_anchor]["splitId"] == split_rows[split_tab]["splitId"] == split_open["splitId"]
          and [split_rows[split_anchor]["splitPaneIndex"], split_rows[split_tab]["splitPaneIndex"]] == [0, 1]
          and split_rows[split_tab]["splitPaneCount"] == 2)
    value(client.tool("page_wait", tabId=split_tab, selector="#name", state="visible"))
    value(client.tool("page_fill", tabId=split_tab, selector="#name", text="Split pane edit"))
    check("page tools edit a tab in split view", js(split_tab, "document.querySelector('#name').value") == "Split pane edit")
    value(client.tool("tab_show", tabId=split_anchor))
    value(client.tool("page_click", tabId=split_anchor, selector="#bottom", humanize=True))
    check("a watched click works in a split pane", "bottom clicked" in events(split_anchor))
    value(client.tool("tab_close", tabId=split_tab))
    remaining = {t["id"]: t for t in value(client.tool("tabs_list"))}
    check("an agent can close its split pane and leave the other tab intact", split_tab not in remaining and split_anchor in remaining and "splitId" not in remaining[split_anchor])
    value(client.tool("tab_close", tabId=split_anchor))
    value(client.tool("tab_show", tabId=user_tab))
    restored = {t["id"]: t for t in value(client.tool("tabs_list"))}
    check("split cleanup restores the user's selected tab", restored[user_tab].get("selected") is True and not restored[tab].get("selected"))
    # A split beside a tab in another space, without select=true, leaves the user's window where it is (#799):
    # no space switch, nothing picked; the split shows when the user next picks it.
    command("cra://action/newSpace")
    time.sleep(1)
    command("cra://debug?spaceCreation=type:Agent%20Split")
    command("cra://debug?spaceCreation=create")
    eventually(lambda: any(t["space"] == "Agent Split" for t in value(client.tool("tabs_list"))) or
               "Agent Split" in failure(client.tool("tab_open", url=url + "/index.html?probe", space="Nowhere")), timeout=10)
    far = value(client.tool("tab_open", url=url + "/index.html?far-anchor", space="Agent Split"))["tabId"]
    value(client.tool("tab_show", tabId=user_tab))
    before_far = {t["id"]: t for t in value(client.tool("tabs_list"))}
    far_split = value(client.tool("tab_open", url=url + "/index.html?far-pane", splitWith=far))
    after_far = {t["id"]: t for t in value(client.tool("tabs_list"))}
    check("splitWith in another space without select leaves the user's window as it was",
          before_far[user_tab].get("active") and after_far[user_tab].get("active") and after_far[user_tab].get("selected")
          and not after_far[far_split["tabId"]].get("selected") and not after_far[far].get("selected")
          and after_far[far].get("splitId") == far_split["splitId"],
          {k: {f: after_far[k].get(f) for f in ("space", "selected", "active", "splitId")} for k in (user_tab, far, far_split["tabId"])})
    value(client.tool("tab_close", tabId=far_split["tabId"]))
    value(client.tool("tab_close", tabId=far))

    # Everything below happens in the hidden tab.
    hidden_cursor_baseline = sum("mcp cursor:" in line for line in (folder / "browser.log").read_text(errors="replace").splitlines())
    value(client.tool("page_click", tabId=tab, selector="#bottom"))
    check("click in a hidden tab", "bottom clicked" in events(tab))
    shot = client.tool("page_screenshot", tabId=tab)["result"]
    image = base64.b64decode(shot["content"][0]["data"])
    size = json.loads(shot["content"][1]["text"])
    check("screenshot of a hidden tab, with its coordinate size", not shot["isError"] and image[:3] == b"\xff\xd8\xff" and size["width"] > 0 and size["height"] > 0)

    snapshot = value(client.tool("page_snapshot", tabId=tab))
    elements = snapshot["elements"]
    ref = lambda name: next(e["ref"] for e in elements if e.get("name") == name and e.get("ref"))
    check("snapshot reaches open shadow roots", any(e["name"] == "Shadow button" for e in elements))
    check("snapshot includes same-site iframe content", snapshot["frames"] >= 1 and any(e["name"] == "Frame button" and e.get("frame") == 1 for e in elements))
    check("snapshot marks the cross-site iframe", any(e.get("crossSite") for e in elements))
    check("untruncated snapshot omits truncatedBy and hint", snapshot["truncated"] is False and "truncatedBy" not in snapshot and "hint" not in snapshot, snapshot)
    for limit in ("bytes", "elements"):
        large = value(client.tool("tab_open", url=url + "/snapshot-" + limit, windowless=True))["tabId"]
        value(client.tool("page_wait", tabId=large, selector="button"))
        snap = value(client.tool("page_snapshot", tabId=large, interactive=True))
        count = len(snap["elements"])
        check(f"snapshot reports the {limit} cutoff", snap["truncated"] and snap.get("truncatedBy") == limit, snap.get("hint"))
        if limit == "bytes":
            check("long names hit the byte limit before the element cap",
                  0 < count < 300 and f"120,000-byte limit after {count} elements" in snap["hint"], snap["hint"])
        else:
            check("short names still reach the element cap", count == 600 and "600 elements" in snap["hint"], snap["hint"])
        expected_total = 300 if limit == "bytes" else 601
        check(f"truncated {limit} snapshot returns nextOffset", snap.get("nextOffset") == count and f"offset={count}" in snap.get("hint", ""), snap)
        collected = list(snap["elements"])
        cursor = snap["nextOffset"]
        while cursor is not None:
            page = value(client.tool("page_snapshot", tabId=large, interactive=True, offset=cursor))
            collected.extend(page["elements"])
            next_cursor = page.get("nextOffset")
            if next_cursor is not None:
                check(f"{limit} pagination strictly advances", next_cursor > cursor, page)
            else:
                check(f"final {limit} page is untruncated without hint", page["truncated"] is False and "truncatedBy" not in page and "hint" not in page, page)
            cursor = next_cursor
        names = [e["name"] for e in collected]
        check(f"{limit} pagination covers all {expected_total} items without duplicates or gaps",
              len(names) == expected_total and len(set(names)) == expected_total and names[0].startswith("0 ") and names[-1].startswith(f"{expected_total - 1} "),
              (len(names), names[0] if names else None, names[-1] if names else None))
        again_first = value(client.tool("page_snapshot", tabId=large, interactive=True, offset=0))["elements"][0]["ref"]
        check(f"{limit} pagination keeps stable refs", again_first == snap["elements"][0]["ref"])
        past = value(client.tool("page_snapshot", tabId=large, interactive=True, offset=expected_total))
        check(f"{limit} past-end offset returns empty with staleness hint",
              past["elements"] == [] and past["truncated"] is False and "nextOffset" not in past and "offset=0" in past.get("hint", ""), past)
        if limit == "elements":
            filtered_all = value(client.tool("page_snapshot", tabId=large, interactive=True, query="50"))["elements"]
            filtered_tail = value(client.tool("page_snapshot", tabId=large, interactive=True, query="50", offset=5))["elements"]
            check("snapshot offset applies after query filter", [e["ref"] for e in filtered_tail] == [e["ref"] for e in filtered_all[5:]], (len(filtered_all), len(filtered_tail)))
            capped = value(client.tool("page_snapshot", tabId=large, interactive=True, query="50", maxElements=5))
            check("small maxElements applies after filtering and points to the first omitted match",
                  capped["elements"] == filtered_all[:5] and capped["truncatedBy"] == "elements" and
                  capped["nextOffset"] == 5 and "5 elements" in capped["hint"] and "offset=5" in capped["hint"], capped)
            resumed = value(client.tool("page_snapshot", tabId=large, interactive=True, query="50", maxElements=5, offset=capped["nextOffset"]))
            check("small maxElements preserves refs on continuation", resumed["elements"] == filtered_tail[:5], resumed)
            exact = value(client.tool("page_snapshot", tabId=large, interactive=True, query="50", maxElements=len(filtered_all)))
            check("exact maxElements boundary omits truncation metadata",
                  len(exact["elements"]) == len(filtered_all) and exact["truncated"] is False and "nextOffset" not in exact and "truncatedBy" not in exact and "hint" not in exact, exact)
            js(large, "document.querySelectorAll('button').forEach((b, i) => { if (i >= 10) b.remove(); })")
            shrunk = value(client.tool("page_snapshot", tabId=large, interactive=True, offset=600))
            check("dynamic shrink reports empty page with staleness hint",
                  shrunk["elements"] == [] and shrunk["truncated"] is False and "nextOffset" not in shrunk and "page changes" in shrunk.get("hint", ""), shrunk)
        value(client.tool("tab_close", tabId=large))
    check("invalid snapshot offset is rejected", all("error" in client.tool("page_snapshot", tabId=tab, offset=bad) for bad in (-1, 1.5, "1")))
    check("invalid snapshot maxElements is rejected", all("error" in client.tool("page_snapshot", tabId=tab, maxElements=bad) for bad in (0, -1, 601, 1.5, True, "10")))
    iframe_idx = next(i for i, e in enumerate(elements) if e["role"] == "Iframe" and not e.get("crossSite"))
    after_iframe = value(client.tool("page_snapshot", tabId=tab, offset=iframe_idx + 1))["elements"]
    check("offset past iframe row still emits same-site iframe descendants with stable ref",
          any(e["name"] == "Frame button" and e.get("frame") == 1 and e.get("ref") == ref("Frame button") for e in after_iframe))

    value(client.tool("page_click", tabId=tab, ref=ref("Shadow button")))
    check("shadow DOM click by ref", "shadow click trusted=true" in events(tab))
    value(client.tool("page_type", tabId=tab, ref=ref("Shadow input"), text="hej"))
    check("shadow DOM typing by ref", "shadow input=hej" in events(tab))

    value(client.tool("page_type", tabId=tab, selector="#rich", text=" and more"))
    check("rich editor typing appends", js(tab, "document.getElementById('rich').innerText.replace(/\\s+/g,' ').trim()") == "Hello world and more")
    value(client.tool("page_type", tabId=tab, text="!"))
    check("typing without a target goes to focus", js(tab, "document.getElementById('rich').innerText").rstrip().endswith("more!"))
    value(client.tool("page_fill", tabId=tab, selector="#rich", text="Line one\nLine two"))
    check("rich editor fill replaces content with lines", js(tab, "document.getElementById('rich').innerText.replace(/\\n+/g,'|').trim()") == "Line one|Line two")
    letter = ("Dear team, this is a long message. " * 40)[:1200]
    filled = client.tool("page_fill", tabId=tab, selector="#rich", text=letter)
    value(filled)
    check("1,200 characters go into a rich editor in under 3 s", filled["seconds"] < 3 and js(tab, "document.getElementById('rich').innerText.replace(/\\s+/g,' ').trim()") == letter.strip())
    long_text = ("Lorem ipsum dolor sit amet. " * 400)[:10000]
    filled = client.tool("page_fill", tabId=tab, selector="#long", text=long_text)
    value(filled)
    check("10,000 characters fill a textarea in under 3 s", filled["seconds"] < 3 and js(tab, "document.getElementById('long').value.length") == 10000)
    check("over 20,000 characters is refused with a reason", "20000 characters" in failure(client.tool("page_type", tabId=tab, selector="#long", text="x" * 20001)))

    value(client.tool("page_type", tabId=tab, selector="#q", text="cra mcp\n"))
    check("a newline in a search box submits it", "searched=cra mcp" in events(tab))
    # Over a plain heading, not the viewport's middle: in a short window (CI's runners show 686×614) the middle is
    # the 10,000-character textarea filled above, which takes the wheel itself, as a real wheel over it would.
    # The heading is centred first, so page_scroll has nothing to scroll into view and only the wheel moves the page.
    js(tab, "document.querySelector('section:has(#search) h2').scrollIntoView({block: 'center'}); 1")
    small = js(tab, "scrollY")
    value(client.tool("page_scroll", tabId=tab, selector="section:has(#search) h2", dy=12))
    check("a small scroll is one real wheel step", 0 < js(tab, "scrollY") - small <= 40)
    compact = value(client.tool("page_snapshot", tabId=tab, interactive=True))["elements"]
    check("interactive snapshot keeps controls only", compact and all(e["role"] not in ("StaticText", "paragraph") for e in compact) and any(e["name"] == "Bottom button" for e in compact))
    found = value(client.tool("page_snapshot", tabId=tab, query="frame input"))["elements"]
    check("snapshot query finds by name, frames included", [e["name"] for e in found] == ["Frame input"])
    check("invalid rootRef arguments are rejected", all("error" in client.tool("page_snapshot", tabId=tab, rootRef=bad) for bad in ("", "x" * 101, 42, True)))
    cross_ref = next(e["ref"] for e in elements if e.get("crossSite") and e.get("ref"))
    cross_sub = value(client.tool("page_snapshot", tabId=tab, rootRef=cross_ref))
    check("rootRef on cross-site iframe keeps notice without leaking siblings",
          cross_sub["rootRef"] == cross_ref and cross_sub["frames"] == 0 and len(cross_sub["elements"]) == 1 and cross_sub["elements"][0].get("crossSite"))
    sub_tab = value(client.tool("tab_open", url=url + "/snapshot-subtree", windowless=True))["tabId"]
    value(client.tool("page_wait", tabId=sub_tab, selector="#shadow-region"))
    sub_top = value(client.tool("page_snapshot", tabId=sub_tab))["elements"]
    sub_ref = lambda n: next(e["ref"] for e in sub_top if e.get("name") == n and e.get("ref"))
    region_a_ref = sub_ref("Region A")
    region_b_ref = sub_ref("Region B")
    shared_all = value(client.tool("page_snapshot", tabId=sub_tab, interactive=True, query="Shared Label"))["elements"]
    check("query finds both Shared Label buttons before scoping", len(shared_all) == 2, shared_all)
    scoped_a = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_a_ref))
    scoped_a_names = [e["name"] for e in scoped_a["elements"]]
    check("rootRef restricts to region and descendants without leaking siblings",
          scoped_a["rootRef"] == region_a_ref and "Alpha text" in scoped_a_names and "Shared Label" in scoped_a_names
          and "Beta text" not in scoped_a_names and "Noise 0" not in scoped_a_names and "Region B" not in scoped_a_names, scoped_a_names)
    scoped_a_offset = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_a_ref, offset=1))
    check("rootRef combines with offset over scoped matches",
          scoped_a_offset["rootRef"] == region_a_ref and scoped_a_offset["truncated"] is False
          and scoped_a_offset["elements"] == scoped_a["elements"][1:], scoped_a_offset)
    scoped_a_past = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_a_ref, offset=len(scoped_a["elements"])))
    check("rootRef with past-end offset returns empty with staleness hint",
          scoped_a_past["rootRef"] == region_a_ref and scoped_a_past["elements"] == [] and scoped_a_past["truncated"] is False
          and "nextOffset" not in scoped_a_past and "offset=0" in scoped_a_past.get("hint", ""), scoped_a_past)
    inside_btn_ref = next(e["ref"] for e in scoped_a["elements"] if e["role"] == "button" and e["name"] == "Shared Label")
    outside_btn_ref = next(e["ref"] for e in shared_all if e["ref"] != inside_btn_ref)
    check("rootRef preserves sensitive editable content protection on container",
          "subtree-secret-marker" not in json.dumps(scoped_a) and "ce-secret-marker" not in json.dumps(scoped_a))
    ce_ref = next(e["ref"] for e in scoped_a["elements"] if e["role"] == "textbox" and e["name"] == "Secret Editor")
    scoped_ce = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=ce_ref))
    check("rootRef on editable element omits value and accessibility children",
          len(scoped_ce["elements"]) == 1 and scoped_ce["elements"][0]["ref"] == ce_ref and "ce-secret-marker" not in json.dumps(scoped_ce), scoped_ce)
    scoped_q = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_a_ref, interactive=True, query="shared label"))
    check("rootRef scopes before interactive and query filtering",
          len(scoped_q["elements"]) == 1 and scoped_q["elements"][0]["role"] == "button" and scoped_q["elements"][0]["ref"] == inside_btn_ref and scoped_q["elements"][0]["ref"] != outside_btn_ref, scoped_q)
    scoped_empty = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_a_ref, query="beta text"))
    check("rootRef with non-matching query returns empty without falling back",
          scoped_empty["elements"] == [] and scoped_empty["truncated"] is False, scoped_empty)
    value(client.tool("page_click", tabId=sub_tab, ref=outside_btn_ref))
    check("scoped snapshot leaves other live refs valid", js(sub_tab, "window.bClicked") == 1)
    scoped_b = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_b_ref))
    check("sibling rootRef remains valid after scoped snapshot", any(e["name"] == "Beta text" for e in scoped_b["elements"]))
    tail_ref = value(client.tool("page_snapshot", tabId=sub_tab, query="Tail Target"))["elements"][0]["ref"]
    tail_sub = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=tail_ref))
    check("rootRef scopes before 600-element budget so tail region is untruncated",
          tail_sub["truncated"] is False and any(e["name"] == "Tail Action" for e in tail_sub["elements"]) and all(not e["name"].startswith("Noise ") for e in tail_sub["elements"]), tail_sub)
    shadow_host_ref = sub_ref("Shadow Host Region")
    shadow_host_sub = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=shadow_host_ref))
    shadow_host_names = [e["name"] for e in shadow_host_sub["elements"]]
    check("rootRef on shadow host includes open shadow descendants without outside leakage",
          "Shadow Inner Button" in shadow_host_names and "Shadow Sibling Button" in shadow_host_names and "Alpha text" not in shadow_host_names, shadow_host_names)
    shadow_inner_ref = next(e["ref"] for e in shadow_host_sub["elements"] if e["name"] == "Shadow Inner")
    shadow_inner_sub = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=shadow_inner_ref))
    shadow_inner_names = [e["name"] for e in shadow_inner_sub["elements"]]
    check("rootRef inside open shadow root excludes shadow siblings",
          "Shadow Inner Button" in shadow_inner_names and "Shadow Sibling Button" not in shadow_inner_names, shadow_inner_names)
    frame_wrap_ref = sub_ref("Frame Wrapper")
    frame_wrap_sub = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=frame_wrap_ref))
    check("rootRef on ancestor includes same-site iframe descendants and frame count",
          frame_wrap_sub["frames"] == 1 and any(e["name"] == "Frame Panel Action" and e.get("frame") == 1 for e in frame_wrap_sub["elements"])
          and all(e["name"] != "Alpha text" for e in frame_wrap_sub["elements"]), frame_wrap_sub)
    iframe_el_ref = next(e["ref"] for e in frame_wrap_sub["elements"] if e["role"] == "Iframe")
    iframe_sub = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=iframe_el_ref))
    check("rootRef on same-site iframe includes its inner elements",
          iframe_sub["frames"] == 1 and any(e["name"] == "Frame Panel Action" and e.get("frame") == 1 for e in iframe_sub["elements"]))
    frame_panel_ref = next(e["ref"] for e in iframe_sub["elements"] if e["name"] == "Frame Panel")
    frame_panel_sub = value(client.tool("page_snapshot", tabId=sub_tab, rootRef=frame_panel_ref))
    frame_panel_names = [e["name"] for e in frame_panel_sub["elements"]]
    check("rootRef inside same-site iframe preserves frame depth and excludes iframe siblings",
          frame_panel_sub["frames"] == 0 and "Frame Panel Action" in frame_panel_names and "Frame Outside Action" not in frame_panel_names
          and all(e.get("frame") == 1 for e in frame_panel_sub["elements"]), frame_panel_sub)
    check("unknown rootRef fails strictly without fallback", "rootRef" in failure(client.tool("page_snapshot", tabId=sub_tab, rootRef="e-nonexistent-999")))
    check("wrong-tab rootRef fails strictly without fallback", "rootRef" in failure(client.tool("page_snapshot", tabId=tab, rootRef=region_a_ref)))
    ephemeral_ref = sub_ref("Ephemeral Region")
    js(sub_tab, "document.getElementById('ephemeral').remove()")
    check("removed rootRef fails strictly without fallback", "rootRef" in failure(client.tool("page_snapshot", tabId=sub_tab, rootRef=ephemeral_ref)))
    hideable_ref = sub_ref("Hideable Region")
    js(sub_tab, "document.getElementById('hideable').style.display = 'none'")
    check("hidden/ignored rootRef fails strictly without fallback", "rootRef" in failure(client.tool("page_snapshot", tabId=sub_tab, rootRef=hideable_ref)))
    value(client.tool("page_navigate", tabId=sub_tab, url=url + "/index.html"))
    value(client.tool("page_wait", tabId=sub_tab, url=url + "/index.html"))
    check("cross-page rootRef fails strictly after navigation", "rootRef" in failure(client.tool("page_snapshot", tabId=sub_tab, rootRef=region_a_ref)))
    value(client.tool("tab_close", tabId=sub_tab))
    check("tab_open in an unknown space names the spaces", "Spaces:" in failure(client.tool("tab_open", url=url + "/index.html", space="No such space")))
    named = value(client.tool("tab_open", url=url + "/index.html", space=listed[tab]["space"].upper()))["tabId"]
    check("tab_open in a named space", next(t for t in value(client.tool("tabs_list")) if t["id"] == named)["space"] == listed[tab]["space"])
    value(client.tool("tab_close", tabId=named))

    value(client.tool("page_click", tabId=tab, selector="#dbl", clickCount=2))
    check("double click", "dblclick trusted=true" in events(tab))
    value(client.tool("page_click", tabId=tab, selector="#dbl", modifiers="Meta"))
    check("modifier click", "meta click trusted=true" in events(tab))
    value(client.tool("page_click", tabId=tab, selector="#ctx", button="right"))
    check("right click", "contextmenu trusted=true" in events(tab))
    value(client.tool("page_click", tabId=tab, selector="#menu-free", button="right"))
    time.sleep(.8)
    menu_report = subprocess.run(["swift", "-e", "import CoreGraphics; let l = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]; let m = l.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == " + str(process.pid) + " && ($0[kCGWindowLayer as String] as? Int ?? 0) == 101 }; for w in m { print(\"\\(w[kCGWindowOwnerName as String] ?? \"\") | \\(w[kCGWindowName as String] ?? \"\") | \\(w[kCGWindowBounds as String] ?? \"\")\") }; print(\"count=\\(m.count)\")"], capture_output=True, text=True).stdout.strip()
    menus = menu_report.rsplit("count=", 1)[-1]
    check("right click opens no native menu over the screen", "free contextmenu trusted=true" in events(tab) and menus == "0", menu_report)
    value(client.tool("page_click", tabId=tab, selector="#middle", button="middle"))
    check("middle click", "auxclick button=1 trusted=true" in events(tab))
    value(client.tool("page_press", tabId=tab, key="k", modifiers="Meta"))
    check("⌘K reaches the page", "cmd-k trusted=true" in events(tab))
    value(client.tool("page_fill", tabId=tab, selector="#kb", text="select me"))
    value(client.tool("page_press", tabId=tab, key="a", modifiers="Meta"))
    value(client.tool("page_type", tabId=tab, text="replaced"))
    check("⌘A selects, as on the Mac", js(tab, "document.getElementById('kb').value") == "replaced")
    check("an unknown key is refused with a reason", "not a key name" in failure(client.tool("page_press", tabId=tab, key="Hyper")))

    value(client.tool("page_select", tabId=tab, selector="#country", label="Spain"))
    check("select by label among shared initials", js(tab, "document.getElementById('country').value") == "es")
    passed = value(client.tool("page_select", tabId=tab, selector="#country", label="Deutschland"))
    check("select reports options typed through", js(tab, "document.getElementById('country').value") == "de2" and "passed through" in passed.get("note", ""))

    box = js(tab, "(() => { const c = document.getElementById('canvas'); c.scrollIntoView({block:'center'}); const r = c.getBoundingClientRect(); return [r.left, r.top]; })()")
    assert not client.tool("page_screenshot", tabId=tab)["result"]["isError"]
    at = value(client.tool("page_click", tabId=tab, x=box[0] + 230, y=box[1] + 40))
    check("x/y click lands on canvas", "canvas green hit" in events(tab) and at["target"].get("tag") == "CANVAS", at)

    value(client.tool("page_click", tabId=tab, ref=ref("Frame button")))
    check("same-site iframe click by ref", eventually(lambda: "frame click trusted=true" in events(tab)))
    value(client.tool("page_type", tabId=tab, ref=ref("Frame input"), text="in frame"))
    check("same-site iframe typing by ref", eventually(lambda: "frame input=in frame" in events(tab)))
    js(tab, "window.events = []")
    frame = js(tab, "(() => { const f = document.getElementById('cross'); f.scrollIntoView({block:'center'}); const r = f.getBoundingClientRect(); return [r.left, r.top]; })()")
    at = value(client.tool("page_click", tabId=tab, x=frame[0] + 40, y=frame[1] + 15))
    check("cross-site iframe click by x/y", eventually(lambda: "frame click trusted=true" in events(tab)) and at["target"].get("tag") == "IFRAME", at)

    value(client.tool("page_hover", tabId=tab, selector="#hov"))
    value(client.tool("page_click", tabId=tab, selector="#revealed"))
    check("hover opens what it reveals", "revealed clicked" in events(tab))
    check("x/y outside the viewport is refused", "outside the viewport" in failure(client.tool("page_click", tabId=tab, x=99999, y=5)))
    check("a hidden element is refused in plain words", "isn't shown on the page" in failure(client.tool("page_fill", tabId=tab, selector="#panel input", text="x")))

    # Dialogs: the page waits for them; the agent sees them and answers.
    alert = client.tool("page_click", tabId=tab, selector="#alert")
    opened = value(alert)
    check("dialog outcome excludes the dialog text", alert["result"]["structuredContent"]["input"] ==
          {"status": "dialog_opened", "dispatchAttempted": True})
    check("an alert is reported by the click that opened it", opened["status"] == "dialog_opened" and opened["dialog"]["message"] == "Hi from alert")
    blocked = client.tool("page_read", tabId=tab)
    check("other tools say a dialog waits, without hanging", "page_dialog" in failure(blocked) and blocked["seconds"] < 1)
    check("tabs_list shows the dialog", next(t for t in value(client.tool("tabs_list")) if t["id"] == tab).get("dialog", {}).get("type") == "alert")
    value(client.tool("page_dialog", tabId=tab, action="accept"))
    check("alert accepted", eventually(lambda: "alert closed" in events(tab)))
    value(client.tool("page_click", tabId=tab, selector="#confirm"))
    value(client.tool("page_dialog", tabId=tab, action="dismiss"))
    check("confirm dismissed", eventually(lambda: "confirm=false" in events(tab)))
    value(client.tool("page_click", tabId=tab, selector="#prompt"))
    value(client.tool("page_dialog", tabId=tab, action="accept", promptText="Victor"))
    check("prompt answered", eventually(lambda: "prompt=Victor" in events(tab)))
    check("page_dialog without a dialog is an error", "No JavaScript dialog" in failure(client.tool("page_dialog", tabId=tab, action="accept")))

    first = value(client.tool("page_console", tabId=tab))
    check("console capture includes earlier messages", any("fixture: bottom clicked" in e["text"] for e in first["entries"]))
    value(client.tool("page_click", tabId=tab, selector="#warn"))
    errors = eventually(lambda: (lambda e: e if any("boom" in x["text"] for x in e) else None)(value(client.tool("page_console", tabId=tab, level="warning"))["entries"]))
    check("console reports warnings and uncaught errors", any(e["level"] == "warning" and "fixture warning" in e["text"] for e in errors) and any(e["level"] == "error" and "fixture boom" in e["text"] for e in errors))

    # Console previews, monotonic IDs, pure-CDP detail expansion (even with scripts off),
    # navigation fallback, and clear. Uses its own hidden tab so the main fixture tab stays put.
    console_tab = value(client.tool("tab_open", url=url + "/agent.html?console-details"))["tabId"]
    value(client.tool("page_wait", tabId=console_tab, selector="#console-details", state="visible"))
    value(client.tool("page_console", tabId=console_tab))
    value(client.tool("page_click", tabId=console_tab, selector="#console-details", changes=False))
    rich_errors = eventually(lambda: (lambda e: e if any("fixture detail" in x["text"] for x in e) and any("fixture stack boom" in x["text"] for x in e) else None)(value(client.tool("page_console", tabId=console_tab, level="error"))["entries"]))
    rich_ids = [e["id"] for e in rich_errors]
    detail_entry = next(e for e in rich_errors if "fixture detail" in e["text"])
    boom_entry = next(e for e in rich_errors if "fixture stack boom" in e["text"])
    check("console list returns monotonic ids, one-level previews and hasMore",
          all(isinstance(i, int) and i >= 1 for i in rich_ids) and rich_ids == sorted(rich_ids) and len(set(rich_ids)) == len(rich_ids)
          and "nested-root" in detail_entry["text"] and "{tag:" in detail_entry["text"] and "[1, 2, 3]" in detail_entry["text"]
          and detail_entry.get("hasMore") is True and boom_entry.get("hasMore") is True,
          {"detail": detail_entry, "boom": boom_entry})
    check("page_console refuses invalid sinceId and mutually exclusive combinations",
          "id doesn't go with level, clear or sinceId" in failure(client.tool("page_console", tabId=console_tab, id=detail_entry["id"], level="error"))
          and "id doesn't go with level, clear or sinceId" in failure(client.tool("page_console", tabId=console_tab, id=detail_entry["id"], clear=True))
          and "id doesn't go with level, clear or sinceId" in failure(client.tool("page_console", tabId=console_tab, id=detail_entry["id"], sinceId=0))
          and "sinceId doesn't go with clear=true" in failure(client.tool("page_console", tabId=console_tab, sinceId=0, clear=True))
          and "sinceId must be at least 0" in failure(client.tool("page_console", tabId=console_tab, sinceId=-1))
          and "sinceId must be at most 1000000000" in failure(client.tool("page_console", tabId=console_tab, sinceId=1_000_000_001))
          and "sinceId must be a whole number" in failure(client.tool("page_console", tabId=console_tab, sinceId=1.5))
          and "sinceId must be a whole number" in failure(client.tool("page_console", tabId=console_tab, sinceId=True))
          and "sinceId must be a whole number" in failure(client.tool("page_console", tabId=console_tab, sinceId="1")))
    since_baseline = value(client.tool("page_console", tabId=console_tab, sinceId=0, clear=False))
    batch1_max = max(e["id"] for e in since_baseline["entries"])
    caught_up = value(client.tool("page_console", tabId=console_tab, sinceId=batch1_max))
    future_since = value(client.tool("page_console", tabId=console_tab, sinceId=batch1_max + 500))
    check("page_console sinceId returns empty results when caught up or past latest id",
          detail_entry["id"] <= batch1_max
          and caught_up == {"entries": [], "count": 0, "contentTrust": "untrusted"}
          and future_since == {"entries": [], "count": 0, "contentTrust": "untrusted"},
          {"caught_up": caught_up, "future": future_since})
    js(console_tab, "console.log('since-batch-log'); console.warn('since-batch-warn'); console.error('since-batch-err'); true")
    batch2 = eventually(lambda: (lambda r: r if len(r["entries"]) == 3 else None)(value(client.tool("page_console", tabId=console_tab, sinceId=batch1_max))))
    batch2_warn = value(client.tool("page_console", tabId=console_tab, sinceId=batch1_max, level="warning"))
    batch2_err = value(client.tool("page_console", tabId=console_tab, sinceId=batch1_max, level="error"))
    check("page_console sinceId returns only newer batch entries and combines with level",
          batch2["count"] == 3 and all(e["id"] > batch1_max for e in batch2["entries"])
          and [e["text"] for e in batch2["entries"]] == ["since-batch-log", "since-batch-warn", "since-batch-err"]
          and set(batch2.keys()) == {"entries", "count", "contentTrust"}
          and batch2_warn["count"] == 2 and [e["text"] for e in batch2_warn["entries"]] == ["since-batch-warn", "since-batch-err"]
          and batch2_err["count"] == 1 and [e["text"] for e in batch2_err["entries"]] == ["since-batch-err"],
          {"batch2": batch2, "warn": batch2_warn, "err": batch2_err})
    # Detail expansion uses Runtime.getProperties without running page JS, so it works with page_evaluate off,
    # and still expands older entries (id <= batch1_max) after incremental sinceId reads.
    command("cra://debug?mcpScripts=off")
    eventually(lambda: not any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    detail = value(client.tool("page_console", tabId=console_tab, id=detail_entry["id"]))
    boom_detail = value(client.tool("page_console", tabId=console_tab, id=boom_entry["id"]))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    counters = js(console_tab, "(() => { const c = [window.consoleCounters.getter, window.consoleCounters.proxy, window.consoleCounters.descriptor]; window.restoreConsoleDescriptor(); return c; })()")
    check("console detail inspection runs no getters, Proxy traps or tampered globals", counters == [0, 0, 0], counters)
    detail_args = detail.get("args", [])
    expanded_obj = detail_args[1] if len(detail_args) > 1 and isinstance(detail_args[1], dict) else {}
    level2 = expanded_obj.get("level1", {}).get("level2", {}) if isinstance(expanded_obj.get("level1"), dict) else {}
    self_val = expanded_obj.get("self")
    self_bounded = (self_val == "[Circular]") or (isinstance(self_val, dict) and isinstance(self_val.get("self", {}).get("self"), str))
    check("console detail expands nested objects to depth 3, skips getters/proxies and bounds cycles",
          len(detail_args) == 4 and detail_args[0] == "fixture detail"
          and expanded_obj.get("tag") == "nested-root"
          and level2.get("leaf") == "ok" and isinstance(level2.get("level3"), str)
          and expanded_obj.get("items") == [10, {"nested": "in-array"}]
          and expanded_obj.get("trapped") == "[Getter]"
          and isinstance(expanded_obj.get("proxy"), str) and "Proxy" in expanded_obj["proxy"]
          and self_bounded and detail.get("argsTruncated") is True
          and detail_args[2] == [1, 2, 3]
          and isinstance(detail_args[3], str) and "Proxy" in detail_args[3],
          detail)
    detail_stack = detail.get("stack", [])
    boom_stack = boom_detail.get("stack", [])
    check("console detail returns multi-frame stacks with 1-based lines and columns",
          len(detail_stack) >= 2 and detail_stack[0].get("function") == "innerConsoleDetail"
          and detail_stack[1].get("function") == "outerConsoleDetail"
          and all(f.get("line", 0) >= 1 and f.get("column", 0) >= 1 for f in detail_stack[:2])
          and len(boom_stack) >= 2 and boom_stack[0].get("function") == "innerConsoleBoom"
          and boom_stack[1].get("function") == "outerConsoleBoom"
          and all(f.get("line", 0) >= 1 and f.get("column", 0) >= 1 for f in boom_stack[:2]),
          {"detail_stack": detail_stack[:4], "boom_stack": boom_stack[:4]})
    value(client.tool("page_navigate", tabId=console_tab, url=url + "/index.html?after-console"))
    value(client.tool("page_wait", tabId=console_tab, url=url + "/index.html?after-console"))
    after_nav = value(client.tool("page_console", tabId=console_tab, id=detail_entry["id"]))
    check("console detail falls back to cached preview with note after navigation",
          "navigated" in after_nav.get("note", "").lower()
          and isinstance(after_nav.get("args", [None, None])[1], str)
          and "nested-root" in after_nav["args"][1]
          and len(after_nav.get("stack", [])) >= 2,
          after_nav)
    cleared = value(client.tool("page_console", tabId=console_tab, clear=True))
    empty_console = value(client.tool("page_console", tabId=console_tab))
    cleared_missing = failure(client.tool("page_console", tabId=console_tab, id=detail_entry["id"]))
    check("console clear empties entries and querying a cleared id returns an error",
          cleared["count"] >= 2 and empty_console["count"] == 0 and empty_console["entries"] == []
          and "no longer in the buffer" in cleared_missing,
          {"cleared_count": cleared["count"], "empty": empty_console, "missing": cleared_missing})
    js(console_tab, "console.log('since-evict-base'); true")
    evict_base = eventually(lambda: (lambda e: e[-1] if e and e[-1]["text"] == "since-evict-base" else None)(value(client.tool("page_console", tabId=console_tab))["entries"]))["id"]
    js(console_tab, "for (let i = 1; i <= 120; i++) console.log('since-trunc-' + i); true")
    trunc_res = eventually(lambda: (lambda r: r if r["count"] == 120 else None)(value(client.tool("page_console", tabId=console_tab, sinceId=evict_base))))
    check("page_console sinceId preserves 100-entry truncation and count",
          len(trunc_res["entries"]) == 100 and trunc_res.get("truncated") == "Showing the last 100."
          and "dropped" not in trunc_res
          and trunc_res["entries"][0]["text"] == "since-trunc-21"
          and trunc_res["entries"][-1]["text"] == "since-trunc-120",
          {"count": trunc_res["count"], "len": len(trunc_res["entries"]), "truncated": trunc_res.get("truncated"), "first": trunc_res["entries"][0]["text"], "last": trunc_res["entries"][-1]["text"]})
    js(console_tab, "for (let i = 121; i <= 370; i++) console.log('since-trunc-' + i); true")
    evict_res = eventually(lambda: (lambda r: r if r.get("dropped", 0) >= 71 and r["entries"] and r["entries"][-1]["text"] == "since-trunc-370" else None)(value(client.tool("page_console", tabId=console_tab, sinceId=evict_base))))
    evict_last_id = evict_res["entries"][-1]["id"]
    evict_tail = value(client.tool("page_console", tabId=console_tab, sinceId=evict_last_id - 5))
    check("page_console sinceId preserves dropped count across ring-buffer eviction",
          evict_res["count"] == 300 and len(evict_res["entries"]) == 100
          and evict_res.get("truncated") == "Showing the last 100." and evict_res.get("dropped") == 71
          and evict_res["entries"][0]["text"] == "since-trunc-271" and evict_res["entries"][-1]["text"] == "since-trunc-370"
          and evict_tail["count"] == 5 and len(evict_tail["entries"]) == 5
          and "truncated" not in evict_tail and evict_tail.get("dropped") == 71
          and evict_tail["entries"][0]["text"] == "since-trunc-366",
          {"evict_count": evict_res["count"], "dropped": evict_res.get("dropped"), "tail": evict_tail})
    value(client.tool("tab_close", tabId=console_tab))

    # CSS styles & cascade inspection: works with page_evaluate off, reads cross-origin stylesheets,
    # resolves var(), marks overridden declarations, and supports refs in shadow DOM and same-site iframes.
    styles_tool = next(t for t in client.call("tools/list")["result"]["tools"] if t["name"] == "page_styles")
    check("page_styles is marked read-only", styles_tool["annotations"]["readOnlyHint"] and not styles_tool["annotations"]["destructiveHint"])
    command("cra://debug?mcpScripts=off")
    eventually(lambda: not any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    styles = eventually(lambda: (lambda r: r if any("styles.css" in (rule.get("source") or "") for rule in r.get("rules", [])) else None)(
        value(client.tool("page_styles", tabId=tab, selector="#style-box", includeInherited=True))
    ))
    styles_box = value(client.tool("page_styles", tabId=tab, selector="#style-box", properties=["padding-left"], box=True))
    shadow_styles = value(client.tool("page_styles", tabId=tab, ref=ref("Shadow button"), properties=["letter-spacing"], box=True))
    frame_styles = value(client.tool("page_styles", tabId=tab, ref=ref("Frame button"), properties=["border-top-left-radius"], box=True))
    hidden_styles = value(client.tool("page_styles", tabId=tab, selector="#panel", box=True))
    invalid_sel = failure(client.tool("page_styles", tabId=tab, selector="[="))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    theme_rule = next((r for r in styles["rules"] if ".style-target.primary" in r["selector"]), {})
    base_rule = next((r for r in styles["rules"] if r["selector"] == ".style-target"), {})
    theme_decls = {d["name"]: d for d in theme_rule.get("declarations", [])}
    base_decls = {d["name"]: d for d in base_rule.get("declarations", [])}
    inline_decls = {d["name"]: d for d in styles.get("inline", [])}
    check("page_styles reads cross-origin cascade with page_evaluate off, redacted source, lines, at-rules, var() and overridden flags",
          styles.get("contentTrust") == "untrusted"
          and "box" not in styles and "boxUnavailable" not in styles and "note" not in styles
          and styles.get("element", {}).get("id") == "style-box"
          and styles.get("computed", {}).get("background-color") == "rgb(16, 128, 64)"
          and "styles.css?token=…" in (theme_rule.get("source") or "")
          and "secretcss" not in json.dumps(styles)
          and theme_rule.get("line") == 13 and base_rule.get("line") == 4
          and "@layer theme" in theme_rule.get("atRules", [])
          and any(a.startswith("@media") for a in theme_rule.get("atRules", []))
          and theme_decls.get("background-color", {}).get("resolved") == "rgb(16, 128, 64)"
          and theme_decls.get("color", {}).get("important") is True
          and theme_decls.get("color", {}).get("value") == "rgb(255, 255, 255)"
          and "overridden" not in theme_decls.get("color", {})
          and inline_decls.get("color", {}).get("overridden") is True
          and base_decls.get("background-color", {}).get("overridden") is True
          and bool(styles.get("inherited")),
          {"theme": theme_rule, "base": base_rule, "inline": styles.get("inline")})
    style_box_geo = styles_box.get("box", {})
    dom_boxes = js(tab, """(() => {
      const b = document.getElementById('style-box').getBoundingClientRect();
      const f = document.getElementById('same');
      const fr = f.getBoundingClientRect();
      const fc = getComputedStyle(f);
      const fb = f.contentDocument.getElementById('fb').getBoundingClientRect();
      const ox = fr.left + f.clientLeft + parseFloat(fc.paddingLeft);
      const oy = fr.top + f.clientTop + parseFloat(fc.paddingTop);
      return {
        styleBox: {x: b.left, y: b.top, width: b.width, height: b.height},
        frameBtn: {x: ox + fb.left, y: oy + fb.top, width: fb.width, height: fb.height}
      };
    })()""")
    check("page_styles with box=true returns viewport box model without JS and matches getBoundingClientRect()",
          styles_box.get("computed") == {"padding-left": "20px"}
          and style_box_geo.get("width", 0) > 0 and style_box_geo.get("height", 0) > 0
          and style_box_geo.get("padding") == {"top": 4, "right": 8, "bottom": 4, "left": 20}
          and all(k in style_box_geo.get("border", {}) and isinstance(style_box_geo["border"][k], (int, float)) and not isinstance(style_box_geo["border"][k], bool) and style_box_geo["border"][k] >= 0 for k in ("top", "right", "bottom", "left"))
          and all(k in style_box_geo.get("margin", {}) and isinstance(style_box_geo["margin"][k], (int, float)) and not isinstance(style_box_geo["margin"][k], bool) for k in ("top", "right", "bottom", "left"))
          and all(abs(style_box_geo[k] - dom_boxes["styleBox"][k]) <= 1.0 for k in ("x", "y", "width", "height")),
          {"box": style_box_geo, "dom": dom_boxes["styleBox"]})
    check("page_styles reaches open shadow root and same-site iframe by ref (including box=true)",
          shadow_styles.get("computed", {}).get("letter-spacing") == "2px"
          and any(r["selector"] == "#sb" for r in shadow_styles.get("rules", []))
          and shadow_styles.get("box", {}).get("width", 0) > 0 and shadow_styles.get("box", {}).get("height", 0) > 0
          and frame_styles.get("computed", {}).get("border-top-left-radius") == "6px"
          and any(r["selector"] == "#fb" for r in frame_styles.get("rules", []))
          and all(abs(frame_styles.get("box", {}).get(k, -99999) - dom_boxes["frameBtn"][k]) <= 1.0 for k in ("x", "y", "width", "height")),
          {"shadow": shadow_styles, "frame": frame_styles, "domFrame": dom_boxes["frameBtn"]})
    check("page_styles with box=true on display:none returns styles with boxUnavailable and note",
          hidden_styles.get("computed", {}).get("display") == "none"
          and "box" not in hidden_styles
          and hidden_styles.get("boxUnavailable") is True
          and bool(hidden_styles.get("note")),
          hidden_styles)
    check("page_styles reports invalid CSS selector cleanly", "Invalid CSS selector" in invalid_sel, invalid_sel)

    # Windowless emulation (width, height, deviceScaleFactor, mobile, colorScheme) updates CSS media queries
    # observed through page_styles even while page_evaluate is turned off.
    command("cra://debug?mcpScripts=off")
    eventually(lambda: not any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    emulate = value(client.tool("tab_open", url=url + "/emulate.html", windowless=True,
                                width=390, height=844, deviceScaleFactor=3, mobile=True, colorScheme="dark"))
    emulate_tab = emulate["tabId"]
    value(client.tool("page_wait", tabId=emulate_tab, selector="#scheme", state="visible"))
    dark_styles = value(client.tool("page_styles", tabId=emulate_tab, selector="#scheme", properties=["color", "background-color"]))
    narrow_styles = value(client.tool("page_styles", tabId=emulate_tab, selector="#layout", properties=["display"]))
    dense_styles = value(client.tool("page_styles", tabId=emulate_tab, selector="#density", properties=["font-size"]))
    switched = value(client.tool("page_viewport", tabId=emulate_tab, width=900, height=700, deviceScaleFactor=1, mobile=False, colorScheme="light"))
    light_styles = value(client.tool("page_styles", tabId=emulate_tab, selector="#scheme", properties=["color", "background-color"]))
    wide_styles = value(client.tool("page_styles", tabId=emulate_tab, selector="#layout", properties=["display"]))
    plain_density = value(client.tool("page_styles", tabId=emulate_tab, selector="#density", properties=["font-size"]))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    check("windowless tab_open + page_viewport drive dark/light, max-width and DPR CSS rules with page_evaluate off",
          emulate.get("viewport") == {"width": 390, "height": 844, "deviceScaleFactor": 3, "mobile": True}
          and emulate.get("colorScheme") == "dark"
          and dark_styles.get("computed", {}).get("color") == "rgb(240, 241, 242)"
          and dark_styles.get("computed", {}).get("background-color") == "rgb(18, 24, 32)"
          and any("prefers-color-scheme: dark" in a for r in dark_styles.get("rules", []) for a in r.get("atRules", []))
          and narrow_styles.get("computed", {}).get("display") == "none"
          and any("max-width: 450px" in a for r in narrow_styles.get("rules", []) for a in r.get("atRules", []))
          and dense_styles.get("computed", {}).get("font-size") == "20px"
          and switched.get("width") == 900 and switched.get("height") == 700
          and switched.get("deviceScaleFactor") == 1 and switched.get("mobile") is False
          and switched.get("colorScheme") == "light" and switched.get("layoutWidth") == 900 and switched.get("emulated") is True
          and light_styles.get("computed", {}).get("color") == "rgb(15, 25, 35)"
          and light_styles.get("computed", {}).get("background-color") == "rgb(245, 246, 247)"
          and any("prefers-color-scheme: light" in a for r in light_styles.get("rules", []) for a in r.get("atRules", []))
          and wide_styles.get("computed", {}).get("display") == "block"
          and not any("max-width: 450px" in a for r in wide_styles.get("rules", []) for a in r.get("atRules", []))
          and plain_density.get("computed", {}).get("font-size") == "14px",
          {"emulate": emulate, "dark": dark_styles, "narrow": narrow_styles, "dense": dense_styles,
           "switched": switched, "light": light_styles, "wide": wide_styles, "plain_density": plain_density})
    value(client.tool("tab_close", tabId=emulate_tab))

    # Instant input by default; paced like a person only when asked.
    # (changes=false: the report's wait for the page to settle isn't input time.)
    fast = client.tool("page_fill", tabId=tab, selector="#long", text="The quick brown fox jumps over the lazy dog, again and again.", changes=False)
    value(fast)
    paced = client.tool("page_fill", tabId=tab, selector="#long", text="The quick brown fox jumps over the lazy dog, again and again.", humanize=True, changes=False)
    value(paced)
    check("input is instant unless humanized", fast["seconds"] < 1.5 and paced["seconds"] > fast["seconds"] + 1, [fast["seconds"], paced["seconds"]])

    # Each action says what it changed: the panel's new fields with refs, and the form post.
    panel = client.tool("page_click", tabId=tab, selector="#open-panel")
    opened = value(panel)
    check("the outcome survives adding changes", panel["result"]["structuredContent"]["input"] ==
          {"status": "completed", "dispatchAttempted": True})
    added = opened["changes"].get("added", [])
    check("a click reports the elements it revealed, with refs", any(line.startswith('textbox "Panel title"') and " e-" in line for line in added), opened["changes"])
    posted = value(client.tool("page_click", tabId=tab, selector="#post"))
    network = posted["changes"].get("network", [])
    check("a click reports its form post, token hidden", any(n["method"] == "POST" and "token=…" in n["url"] and "hunter2" not in n["url"] and n.get("status") == "200" for n in network), posted["changes"])
    quiet = value(client.tool("page_click", tabId=tab, selector="#dbl", changes=False))
    check("changes=false skips the report", "changes" not in quiet)
    reload_tab = value(client.tool("tab_open", url=url + "/changes-reload", windowless=True))["tabId"]
    value(client.tool("page_wait", tabId=reload_tab, selector="#noop"))
    value(client.tool("page_click", tabId=reload_tab, selector="#noop"))
    unchanged = value(client.tool("page_click", tabId=reload_tab, selector="#noop"))
    check("a genuine no-op click keeps the unchanged message",
          unchanged.get("changes") == "Nothing on the page changed that an agent can act on.", unchanged)
    reloaded = value(client.tool("page_click", tabId=reload_tab, selector="#reload"))
    reload_changes = reloaded.get("changes", {})
    check("same-URL reload reports a new document without diffUnavailable",
          isinstance(reload_changes, dict) and reload_changes.get("document") == "new"
          and "url" not in reload_changes and "diffUnavailable" not in reload_changes
          and "truncated" not in reload_changes
          and any('button "Reload"' in line for line in reload_changes.get("added", [])),
          reloaded)
    value(client.tool("tab_close", tabId=reload_tab))
    trunc_tab = value(client.tool("tab_open", url=url + "/changes-truncated", windowless=True))["tabId"]
    value(client.tool("page_wait", tabId=trunc_tab, selector="#prepend"))
    trunc_click = value(client.tool("page_click", tabId=trunc_tab, selector="#prepend"))
    trunc_changes = trunc_click.get("changes")
    check("truncated interactive snapshots mark diffUnavailable without false adds or removals",
          isinstance(trunc_changes, dict) and trunc_changes.get("diffUnavailable") is True
          and trunc_changes.get("truncated") is True
          and "added" not in trunc_changes and "removed" not in trunc_changes,
          trunc_click)
    value(client.tool("tab_close", tabId=trunc_tab))

    # A field the page replaces when it's clicked (Wikipedia's search box) is followed.
    swapped = value(client.tool("page_type", tabId=tab, selector="#swap", text="cra"))
    check("typing follows a field replaced on focus", "retargeted" in swapped and js(tab, "document.getElementById('swap-live').value") == "cra", swapped)
    elements = value(client.tool("page_snapshot", tabId=tab))["elements"]
    old_ref = next(e["ref"] for e in elements if e["name"] == "Redraw me")
    value(client.tool("page_click", tabId=tab, selector="#redraw"))
    redraw = client.tool("page_click", tabId=tab, ref=old_ref)
    stale = failure(redraw)
    check("a redrawn ref is refused before input", redraw["result"]["structuredContent"]["input"]["status"] == "not_dispatched"
          and redraw["result"]["structuredContent"]["input"]["dispatchAttempted"] is False)
    check("a stale ref names its redrawn element", "redrew it" in stale and "e-" in stale.split("redrew it")[1], stale)
    stale_styles = failure(client.tool("page_styles", tabId=tab, ref=old_ref))
    check("page_styles refuses a detached stale ref and names its redrawn element",
          "Stale" in stale_styles and "redrew it" in stale_styles, stale_styles)

    # Date, time, colour and range take their value directly.
    date = client.tool("page_fill", tabId=tab, selector="#date", text="2026-11-09")
    value(date)
    check("the outcome omits the field value", date["result"]["structuredContent"]["input"] ==
          {"status": "completed", "dispatchAttempted": True})
    value(client.tool("page_fill", tabId=tab, selector="#time", text="2:30 PM"))
    value(client.tool("page_fill", tabId=tab, selector="#color", text="#3B82F6"))
    value(client.tool("page_fill", tabId=tab, selector="#range", text="40"))
    check("typed inputs take their values", js(tab, "[date.value, time.value, color.value, range.value].join(' ')") == "2026-11-09 14:30 #3b82f6 40")
    check("a value in the wrong format is refused", "takes 2026-11-09" in failure(client.tool("page_fill", tabId=tab, selector="#date", text="9 Nov")))

    # Custom dropdowns: a typeahead and a button that opens a listbox.
    picked = value(client.tool("page_select", tabId=tab, selector="#fruit", label="Banana"))
    check("a typeahead combobox picks its option", "fruit=Banana trusted=true" in events(tab), picked)
    value(client.tool("page_select", tabId=tab, selector="#size", label="Medium"))
    check("a button's listbox picks its option", "size=Medium" in events(tab))
    check("an option that isn't there is refused with what shows", "Showing: Small | Medium | Large" in failure(client.tool("page_select", tabId=tab, selector="#size", label="Huge")))

    # Several steps in one call; the first failure stops the rest.
    batch = client.tool("page_batch", tabId=tab, steps=[
        {"tool": "page_fill", "arguments": {"selector": "#kb", "text": "batched"}},
        {"tool": "page_click", "arguments": {"selector": "#missing"}},
        {"tool": "page_read", "arguments": {}}])
    texts = [c["text"] for c in batch["result"]["content"] if c["type"] == "text"]
    rows = batch["result"]["structuredContent"]["steps"]
    check("page_batch indexes the failure and the skipped step",
          [(r["step"], r["tool"], r["status"], r["contentStart"], r["contentCount"]) for r in rows] ==
          [(1, "page_fill", "succeeded", 0, 1), (2, "page_click", "failed", 1, 1), (3, "page_read", "not_run", 2, 1)], rows)
    check("page_batch runs steps in order and stops at a failure", batch["result"]["isError"] and texts[0].startswith("1. page_fill: ")
          and texts[1].startswith("2. page_click failed") and texts[2] == "3. page_read: not run" and js(tab, "document.getElementById('kb').value") == "batched", texts)

    # A step naming another tab is refused, not run on this one (it would type into the wrong page).
    elsewhere = client.tool("page_batch", tabId=tab, steps=[
        {"tool": "page_read", "arguments": {"tabId": tab}},
        {"tool": "page_fill", "arguments": {"tabId": "00000000-0000-0000-0000-000000000000", "selector": "#kb", "text": "wrong page"}}])
    texts = [c["text"] for c in elsewhere["result"]["content"] if c["type"] == "text"]
    check("a cross-tab refusal belongs to the step that named it",
          [r["status"] for r in elsewhere["result"]["structuredContent"]["steps"]] == ["succeeded", "failed"])
    check("page_batch refuses a step that names another tab", elsewhere["result"]["isError"] and texts[0].startswith("1. page_read: ")
          and texts[1].startswith("2. page_fill failed: This step names another tab") and js(tab, "document.getElementById('kb').value") == "batched", texts)

    mixed = client.tool("page_batch", tabId=tab, steps=[{"tool": "page_screenshot"}, {"tool": "page_read"}])["result"]
    rows = mixed["structuredContent"]["steps"]
    check("a screenshot and its description belong to one step", not mixed["isError"] and
          [(r["status"], r["contentStart"], r["contentCount"]) for r in rows] == [("succeeded", 0, 2), ("succeeded", 2, 1)] and
          [item["type"] for item in mixed["content"]] == ["image", "text", "text"] and
          mixed["content"][0]["data"] not in json.dumps(rows), rows)

    # The network log: writes only, token hidden, monotonic id, detail headers/redirects/timing/bodies, and redaction.
    started = value(client.tool("page_network", tabId=tab))
    value(client.tool("page_click", tabId=tab, selector="#post", changes=False))
    writes = eventually(lambda: value(client.tool("page_network", tabId=tab, writesOnly=True))["requests"])
    check("page_network logs requests with tokens hidden",
          "Capture started" in started.get("note", "") and writes[-1]["method"] == "POST"
          and "token=…" in writes[-1]["url"] and isinstance(writes[-1].get("id"), int) and writes[-1].get("hasMore") is True,
          writes)

    net_tab = value(client.tool("tab_open", url=url + "/agent.html?network-details"))["tabId"]
    value(client.tool("page_wait", tabId=net_tab, selector="#net-small", state="visible"))
    value(client.tool("page_network", tabId=net_tab))
    check("page_network refuses invalid id/body combinations",
          "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter" in failure(client.tool("page_network", tabId=net_tab, id=1, writesOnly=True))
          and "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter" in failure(client.tool("page_network", tabId=net_tab, id=1, failedOnly=True))
          and "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter" in failure(client.tool("page_network", tabId=net_tab, id=1, failedOnly=False))
          and "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter" in failure(client.tool("page_network", tabId=net_tab, id=1, clear=True))
          and "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter" in failure(client.tool("page_network", tabId=net_tab, id=1, resourceTypes=["Fetch"]))
          and "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter" in failure(client.tool("page_network", tabId=net_tab, id=1, urlFilter="/api/"))
          and "urlFilter must not be empty" in failure(client.tool("page_network", tabId=net_tab, urlFilter="   "))
          and "body needs id" in failure(client.tool("page_network", tabId=net_tab, body=True)))
    value(client.tool("page_click", tabId=net_tab, selector="#net-small", changes=False))
    value(client.tool("page_click", tabId=net_tab, selector="#net-large", changes=False))
    value(client.tool("page_click", tabId=net_tab, selector="#net-binary", changes=False))
    eventually(lambda: (lambda ev: all(x in ev for x in ("net-small 200", "net-large 200", "net-binary 200")))(events(net_tab)))
    fetch_list = eventually(lambda: (lambda reqs: reqs if len(reqs) >= 3 and all(r.get("state") is None for r in reqs[-3:]) else None)(
        value(client.tool("page_network", tabId=net_tab, resourceTypes=["fetch"]))["requests"]))
    check("page_network resourceTypes filters case-insensitively",
          all(r["type"].lower() == "fetch" for r in fetch_list)
          and any("/api/detail" in r["url"] for r in fetch_list)
          and any("/api/large-post" in r["url"] for r in fetch_list)
          and any("/api/binary" in r["url"] for r in fetch_list),
          fetch_list)
    small_req = next(r for r in fetch_list if "/api/detail" in r["url"])
    large_req = next(r for r in fetch_list if "/api/large-post" in r["url"])
    bin_req = next(r for r in fetch_list if "/api/binary" in r["url"])

    small_detail = eventually(lambda: (lambda d: d if d.get("timing", {}).get("durationMs", -1) >= 0 else None)(
        value(client.tool("page_network", tabId=net_tab, id=small_req["id"]))))
    small_serialized = json.dumps(small_detail)
    check("page_network(id:) returns redacted headers, timing and initiator without bodies by default",
          "requestBody" not in small_detail and "responseBody" not in small_detail
          and small_detail.get("hasRequestBody") is True and small_detail.get("hasResponseBody") is True
          and small_detail.get("requestHeaders", {}).get("authorization") == "…"
          and small_detail.get("requestHeaders", {}).get("x-custom-secret") == "…"
          and small_detail.get("requestHeaders", {}).get("x-request-id") == "req-small-1"
          and small_detail.get("responseHeaders", {}).get("access-control-allow-credentials") == "true"
          and small_detail.get("responseHeaders", {}).get("set-cookie") in (None, "…")
          and small_detail.get("responseHeaders", {}).get("x-custom-secret") == "…"
          and "token=…" in small_detail.get("responseHeaders", {}).get("link", "")
          and '; rel="next"' in small_detail.get("responseHeaders", {}).get("link", "")
          and small_detail.get("timing", {}).get("durationMs", -1) >= 0
          and small_detail.get("initiator", {}).get("type") in ("script", "other")
          and all(s not in small_serialized for s in ("client_bearer_secret", "custom_hdr_secret", "resp_hdr_secret", "server_cookie_secret", "url_secret", "link_secret")),
          small_detail)

    # With page_evaluate on: a Fetch POST body is redacted (also over 16 KB, via Network.getRequestPostData) and a binary
    # response body is skipped.
    # A request's state leaves pending when its response starts, its body only once Chromium has the last byte: until then
    # page_network skips the body as in_progress (slow CI runners showed an empty responseBody here).
    def finished_bodies(req):
        return eventually(lambda: (lambda b: b if b.get("responseBodySkipped") != "in_progress" else None)(
            value(client.tool("page_network", tabId=net_tab, id=req["id"], body=True))))
    small_bodies = finished_bodies(small_req)
    small_req_body = small_bodies.get("requestBody", "")
    small_resp_body = small_bodies.get("responseBody", "")
    check("page_network(id:, body=true) redacts Fetch bodies when page_evaluate is on",
          all(k in small_req_body for k in ("statusCode", "errorCode", "primaryKey", "state"))
          and all(s not in small_req_body for s in ("req_pw_secret", "req_api_secret", "req_auth_code", "req_hmac_sig", "embedded_tok_secret"))
          and "token=…" in small_req_body
          and all(k in small_resp_body for k in ("statusCode", "primaryKey", "state"))
          and all(s not in small_resp_body for s in ("resp_pw_secret", "resp_access_tok")),
          small_bodies)

    large_bodies = finished_bodies(large_req)
    large_req_body = large_bodies.get("requestBody", "")
    large_resp_body = large_bodies.get("responseBody", "")
    check("page_network fetches >16KB POST via Network.getRequestPostData, redacts, and truncates to 16KB",
          large_bodies.get("requestBodyTruncated") is True and len(large_req_body.encode("utf-8")) <= 16384
          and "statusCode" in large_req_body and "large_pw_secret" not in large_req_body
          and "received" in large_resp_body and "resp_large_tok_secret" not in large_resp_body,
          {"req_len": len(large_req_body), "resp": large_resp_body, "trunc": large_bodies.get("requestBodyTruncated"),
           "respSkipped": large_bodies.get("responseBodySkipped")})

    bin_bodies = finished_bodies(bin_req)
    check("page_network skips binary response body without emitting base64",
          "responseBody" not in bin_bodies and bin_bodies.get("responseBodySkipped") == "binary",
          bin_bodies)

    js(net_tab, """Promise.allSettled([
        fetch('/api/net-ok?token=ok_sec').then(r => r.text()),
        fetch('/api/net-redir-ok?token=rok_sec').then(r => r.text()),
        fetch('/api/net-redir-only?token=ro_sec').then(r => r.text()),
        fetch('/api/net-404?token=nf_sec').then(r => r.text()),
        fetch('/api/net-redir-404?token=r404_sec').then(r => r.text()),
        fetch('/api/net-500?token=err500_sec', {method: 'POST', body: 'x'}).then(r => r.text()),
        fetch('/api/net-fail?token=drop_sec').then(r => r.text())
    ]).then(() => 'done')""")
    failed_list = eventually(lambda: (lambda r: r if len(r["requests"]) == 4 and all(x.get("state") != "pending" for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=net_tab, failedOnly=True))))
    failed_reqs = failed_list["requests"]
    failed_serialized = json.dumps(failed_list)
    failed_writes = value(client.tool("page_network", tabId=net_tab, failedOnly=True, writesOnly=True, resourceTypes=["fetch"]))["requests"]
    ok_row = next(r for r in value(client.tool("page_network", tabId=net_tab))["requests"] if "/api/net-ok?token=" in r["url"])
    ok_detail = value(client.tool("page_network", tabId=net_tab, id=ok_row["id"]))
    check("page_network failedOnly keeps 4xx, 5xx, redirect-to-404 and network errors while excluding 200 and redirects",
          failed_list.get("count") == 4
          and any("/api/net-404?token=…" in r["url"] and r.get("status") == "404" for r in failed_reqs)
          and any("/api/net-404?from=redir&token=…" in r["url"] and r.get("status") == "302 → 404" for r in failed_reqs)
          and any("/api/net-500?token=…" in r["url"] and r.get("method") == "POST" and r.get("status") == "500" for r in failed_reqs)
          and any("/api/net-fail?token=…" in r["url"] and r.get("state") == "failed" for r in failed_reqs)
          and not any("/api/net-ok" in r["url"] or "/api/net-redir-only" in r["url"] for r in failed_reqs)
          and all(s not in failed_serialized for s in ("nf_sec", "r404_sec", "redir_404_sec", "err500_sec", "drop_sec"))
          and len(failed_writes) == 1 and "/api/net-500" in failed_writes[0]["url"]
          and ok_detail.get("id") == ok_row["id"] and ok_detail.get("status") == "200" and "ok_sec" not in json.dumps(ok_detail),
          {"failed": failed_list, "writes": failed_writes, "ok_detail": ok_detail})

    filtered_list = value(client.tool("page_network", tabId=net_tab, urlFilter="/API/NET-500"))
    filtered_secret = value(client.tool("page_network", tabId=net_tab, urlFilter="err500_sec"))
    check("page_network urlFilter matches redacted URLs case-insensitively",
          filtered_list.get("count") == 1
          and "/api/net-500?token=…" in filtered_list["requests"][0]["url"]
          and filtered_secret.get("count") == 0,
          {"filtered": filtered_list, "secret": filtered_secret})

    # With page_evaluate off a body is refused: redaction goes by field name and can't know every private field. id
    # alone still gives headers, redirects and timing.
    command("cra://debug?mcpScripts=off")
    eventually(lambda: not any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    check("page_network(id:, body=true) is refused while page_evaluate is off",
          "Let agents run JavaScript in pages" in failure(client.tool("page_network", tabId=net_tab, id=small_req["id"], body=True)))
    prg_click = value(client.tool("page_click", tabId=net_tab, selector="#net-prg-submit"))
    value(client.tool("page_wait", tabId=net_tab, url=url + "/index.html?prg=done&code=oauthsecret&page=1"))
    prg_changes = prg_click.get("changes", {}).get("network", []) if isinstance(prg_click.get("changes"), dict) else []
    prg_list = eventually(lambda: (lambda reqs: reqs if reqs and reqs[-1].get("status") == "302 → 200" else None)(
        value(client.tool("page_network", tabId=net_tab, writesOnly=True, resourceTypes=["Document"]))["requests"]))
    prg_detail = value(client.tool("page_network", tabId=net_tab, id=prg_list[-1]["id"]))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    check("PRG POST -> 302 -> GET preserves POST and scrubs Location with page_evaluate off",
          (not prg_changes or any(n["method"] == "POST" and n.get("status") == "302 → 200" and "code=…" in n["url"] and "oauthsecret" not in n["url"] for n in prg_changes))
          and prg_list[-1]["method"] == "POST" and prg_list[-1]["status"] == "302 → 200"
          and prg_detail.get("method") == "POST" and prg_detail.get("finalMethod") == "GET"
          and len(prg_detail.get("redirects", [])) == 1 and prg_detail["redirects"][0].get("status") == 302
          and "code=…" in prg_detail["redirects"][0].get("toUrl", "") and "oauthsecret" not in json.dumps(prg_detail)
          and "requestBody" not in prg_detail and "responseBody" not in prg_detail,
          {"changes": prg_changes, "detail": prg_detail})

    value(client.tool("page_navigate", tabId=net_tab, url=url + "/index.html?after-net"))
    value(client.tool("page_wait", tabId=net_tab, url=url + "/index.html?after-net"))
    after_net_nav = value(client.tool("page_network", tabId=net_tab, id=small_req["id"], body=True))
    check("page_network detail falls back gracefully after navigation",
          after_net_nav.get("responseBodySkipped") == "unavailable" and "navigated" in after_net_nav.get("note", "").lower(),
          after_net_nav)
    cleared_net = value(client.tool("page_network", tabId=net_tab, clear=True))
    empty_net = value(client.tool("page_network", tabId=net_tab))
    cleared_net_missing = failure(client.tool("page_network", tabId=net_tab, id=small_req["id"]))
    check("page_network clear empties entries and querying a cleared id returns an error",
          cleared_net["count"] >= 4 and empty_net["count"] == 0 and empty_net["requests"] == []
          and "no longer in the buffer" in cleared_net_missing,
          {"cleared": cleared_net["count"], "empty": empty_net, "missing": cleared_net_missing})
    value(client.tool("tab_close", tabId=net_tab))

    # page_mock: loopback same-origin request mocking, status/headers/wildcards/errors,
    # unmocked passthrough, origin rejections, navigation/scripts-off/disconnect/close cleanup.
    mock_tab = value(client.tool("tab_open", url=url + "/mock.html?mock=1"))["tabId"]
    value(client.tool("page_wait", tabId=mock_tab, selector="#mock-fetch-live", state="visible"))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("mock_tab baseline fetch reaches live server",
          eventually(lambda: '"source":"server"' in js(mock_tab, "document.getElementById('mock-out').textContent")))

    mock_set = value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", body='{"source":"mock","items":[]}'))
    check("page_mock set returns origin and rule summary",
          mock_set.get("status") == "set" and mock_set.get("origin") == url and mock_set.get("ruleCount") == 1,
          mock_set)
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("page_mock fulfills JSON 200 with default content-type",
          eventually(lambda: 'GET:200:application/json; charset=utf-8::{"source":"mock","items":[]}' == js(mock_tab, "document.getElementById('mock-out').textContent")))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-unmocked", changes=False))
    check("unmocked same-origin endpoint reaches live server",
          eventually(lambda: 'UNMOCKED:200:{"source":"server","mode":"unmocked"}' == js(mock_tab, "document.getElementById('mock-out').textContent")))

    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", status=404,
                      contentType="text/plain; charset=utf-8", headers={"X-Mock": "hit-404"}, body="missing-mock"))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("page_mock fulfills custom status, contentType and headers",
          eventually(lambda: "GET:404:text/plain; charset=utf-8:hit-404:missing-mock" == js(mock_tab, "document.getElementById('mock-out').textContent")))

    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-submit", method="POST", status=201, body='{"source":"mock","created":true}'))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-post-submit", changes=False))
    check("page_mock matches method-scoped POST rule",
          eventually(lambda: 'POST:201:{"source":"mock","created":true}' == js(mock_tab, "document.getElementById('mock-out').textContent")))

    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock/*", body='{"source":"wildcard"}'))
    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock/exact", body='{"source":"exact"}'))
    mock_wild_res = js(mock_tab, "Promise.all([fetch('/api/mock/other').then(r=>r.text()), fetch('/api/mock/exact').then(r=>r.text())])")
    check("page_mock wildcard and exact precedence work while unmocked stays live",
          mock_wild_res == ['{"source":"wildcard"}', '{"source":"exact"}'], mock_wild_res)

    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", error="Failed"))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("page_mock simulates network error via Fetch.failRequest",
          eventually(lambda: js(mock_tab, "document.getElementById('mock-out').textContent").startswith("ERR:")))

    listed_mocks = value(client.tool("page_mock", tabId=mock_tab, action="list"))
    check("page_mock list summarizes active rules without inline bodies",
          listed_mocks.get("count") == 4 and listed_mocks.get("origin") == url
          and all("body" not in r for r in listed_mocks.get("rules", [])),
          listed_mocks)

    check("page_mock rejects non-loopback, cross-origin, file, and cross-origin Location rules",
          "loopback" in failure(client.tool("page_mock", tabId=mock_tab, action="set", url="https://example.com/api", body="{}"))
          and "origin" in failure(client.tool("page_mock", tabId=mock_tab, action="set", url="http://localhost:" + str(servers[0].server_port) + "/api/mock-live", body="{}"))
          and "origin" in failure(client.tool("page_mock", tabId=mock_tab, action="set", url="http://127.0.0.1:" + str(other_site) + "/api/mock-live", body="{}"))
          and "loopback" in failure(client.tool("page_mock", tabId=mock_tab, action="set", url="file:///etc/passwd", body="{}"))
          and "Location" in failure(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", status=302, headers={"Location": "https://example.com/steal"}))
          and "origin" in failure(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", status=302, headers={"Location": "http://localhost:" + str(other_site) + "/steal"})))

    # Clearing exact rule falls back to wildcard; clear all restores real server.
    value(client.tool("page_mock", tabId=mock_tab, action="clear", url="/api/mock/exact"))
    after_partial_clear = js(mock_tab, "fetch('/api/mock/exact').then(r=>r.text())")
    check("page_mock clear(url) removes exact rule and leaves wildcard", after_partial_clear == '{"source":"wildcard"}', after_partial_clear)
    value(client.tool("page_mock", tabId=mock_tab, action="clear"))
    check("page_mock clear removes all rules", value(client.tool("page_mock", tabId=mock_tab, action="list")).get("count") == 0)

    # Same-origin reload and navigation keep mocks; cross-origin navigation clears them.
    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", body='{"source":"persisted"}'))
    value(client.tool("page_history", tabId=mock_tab, action="reload"))
    value(client.tool("page_wait", tabId=mock_tab, selector="#mock-fetch-live", state="visible"))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("page_mock persists across same-origin reload",
          eventually(lambda: '{"source":"persisted"}' in js(mock_tab, "document.getElementById('mock-out').textContent")))
    value(client.tool("page_navigate", tabId=mock_tab, url=url + "/mock.html?mock=2"))
    value(client.tool("page_wait", tabId=mock_tab, url=url + "/mock.html?mock=2", selector="#mock-fetch-live", state="visible"))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("page_mock persists across same-origin navigation",
          eventually(lambda: '{"source":"persisted"}' in js(mock_tab, "document.getElementById('mock-out').textContent")))
    value(client.tool("page_navigate", tabId=mock_tab, url="http://localhost:" + str(other_site) + "/mock.html?mock-cross=1"))
    value(client.tool("page_wait", tabId=mock_tab, url="http://localhost:" + str(other_site) + "/mock.html?mock-cross=1", selector="#mock-fetch-live", state="visible"))
    check("page_mock clears automatically on cross-origin navigation",
          eventually(lambda: value(client.tool("page_mock", tabId=mock_tab, action="list")).get("count") == 0))

    # Turning mcpScripts=off clears active mocks immediately.
    value(client.tool("page_navigate", tabId=mock_tab, url=url + "/mock.html?mock=3"))
    value(client.tool("page_wait", tabId=mock_tab, url=url + "/mock.html?mock=3", selector="#mock-fetch-live", state="visible"))
    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", body='{"source":"before-off"}'))
    command("cra://debug?mcpScripts=off")
    eventually(lambda: "page_mock" not in [t["name"] for t in client.call("tools/list")["result"]["tools"]])
    check("page_mock is refused while mcpScripts=off", "page_mock is off" in failure(client.tool("page_mock", tabId=mock_tab, action="list")))
    value(client.tool("page_click", tabId=mock_tab, selector="#mock-fetch-live", changes=False))
    check("turning mcpScripts=off immediately restores live responses",
          eventually(lambda: '"source":"server"' in value(client.tool("page_read", tabId=mock_tab))["text"]))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: "page_mock" in [t["name"] for t in client.call("tools/list")["result"]["tools"]])
    check("turning mcpScripts=off cleared active mocks permanently", value(client.tool("page_mock", tabId=mock_tab, action="list")).get("count") == 0)

    # Disconnecting one MCP client clears only its own rules on a shared tab, keeping other clients' mocks active.
    client_a = Client()
    client_b = Client()
    value(client_a.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", body='{"source":"client-a"}'))
    value(client_b.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock/other", body='{"source":"client-b"}'))
    both_mocked = js(mock_tab, "Promise.all([fetch('/api/mock-live').then(r=>r.text()), fetch('/api/mock/other').then(r=>r.text())])")
    check("two clients mock distinct endpoints on the same tab",
          both_mocked == ['{"source":"client-a"}', '{"source":"client-b"}'],
          both_mocked)
    client_a.close()
    check("disconnecting client A removes only client A's rule",
          eventually(lambda: (lambda l: l.get("count") == 1 and len(l.get("rules", [])) == 1 and l["rules"][0]["url"].endswith("/api/mock/other"))(
              value(client.tool("page_mock", tabId=mock_tab, action="list")))))
    after_a_disconnect = js(mock_tab, "Promise.all([fetch('/api/mock-live').then(r=>r.text()), fetch('/api/mock/other').then(r=>r.text())])")
    check("after client A disconnects /api/mock-live hits live server while /api/mock/other stays mocked",
          after_a_disconnect == ['{"source":"server","mode":"live"}', '{"source":"client-b"}'],
          after_a_disconnect)
    client_b.close()
    check("disconnecting client B clears remaining rules",
          eventually(lambda: value(client.tool("page_mock", tabId=mock_tab, action="list")).get("count") == 0))
    after_b_disconnect = js(mock_tab, "Promise.all([fetch('/api/mock-live').then(r=>r.text()), fetch('/api/mock/other').then(r=>r.text())])")
    check("after client B disconnects live server responds on both endpoints",
          after_b_disconnect == ['{"source":"server","mode":"live"}', '{"source":"server","other":true}'],
          after_b_disconnect)

    # Interrupted first-enable setup (cancellation or mid-call dialog) must never leave Fetch paused and hanging subsequent requests.
    interrupt_tab = value(client.tool("tab_open", url=url + "/mock.html?mock-interrupt"))["tabId"]
    value(client.tool("page_wait", tabId=interrupt_tab, selector="#mock-fetch-live", state="visible"))
    client.next_id += 1
    cancel_mock_id = client.next_id
    client.proc.stdin.write(
        json.dumps({"jsonrpc": "2.0", "id": cancel_mock_id, "method": "tools/call",
                    "params": {"name": "page_mock", "arguments": {"tabId": interrupt_tab, "action": "set", "url": "/api/mock-live", "body": '{"source":"cancelled-setup"}'}}}).encode() + b"\n"
        + json.dumps({"jsonrpc": "2.0", "method": "notifications/cancelled",
                      "params": {"requestId": cancel_mock_id}}).encode() + b"\n"
    )
    client.proc.stdin.flush()
    cancel_reply = json.loads(client.proc.stdout.readline())
    assert cancel_reply["id"] == cancel_mock_id, cancel_reply
    after_cancel_count = value(client.tool("page_mock", tabId=interrupt_tab, action="list")).get("count")
    assert (cancel_reply["result"]["isError"] and after_cancel_count == 0) or (not cancel_reply["result"]["isError"] and after_cancel_count == 1), (cancel_reply, after_cancel_count)
    js(interrupt_tab, "document.getElementById('mock-out').textContent = 'pending'")
    value(client.tool("page_click", tabId=interrupt_tab, selector="#mock-fetch-live", changes=False))
    cancel_started = time.monotonic()
    expected_after_cancel = '"source":"server"' if after_cancel_count == 0 else '{"source":"cancelled-setup"}'
    check("fetch finishes promptly after cancelled first page_mock setup",
          eventually(lambda: expected_after_cancel in js(interrupt_tab, "document.getElementById('mock-out').textContent"), timeout=2)
          and (time.monotonic() - cancel_started) < 2)
    value(client.tool("page_mock", tabId=interrupt_tab, action="clear"))
    check("cancelled setup tab closes cleanly", value(client.tool("tab_close", tabId=interrupt_tab)).get("status") == "closed")

    dialog_tab = value(client.tool("tab_open", url=url + "/mock.html?mock-dialog-interrupt"))["tabId"]
    value(client.tool("page_wait", tabId=dialog_tab, selector="#mock-fetch-live", state="visible"))
    value(client.tool("page_evaluate", tabId=dialog_tab, expression="setTimeout(() => alert('mock-interrupt'), 5)"))
    dialog_reply = client.tool("page_mock", tabId=dialog_tab, action="set", url="/api/mock-live", body='{"source":"dialog-setup"}')
    eventually(lambda: not client.tool("page_dialog", tabId=dialog_tab, action="dismiss")["result"]["isError"], timeout=2)
    after_dialog_count = value(client.tool("page_mock", tabId=dialog_tab, action="list")).get("count")
    assert (dialog_reply["result"]["isError"] and after_dialog_count == 0) or (not dialog_reply["result"]["isError"] and after_dialog_count == 1), (dialog_reply, after_dialog_count)
    js(dialog_tab, "document.getElementById('mock-out').textContent = 'pending'")
    value(client.tool("page_click", tabId=dialog_tab, selector="#mock-fetch-live", changes=False))
    dialog_started = time.monotonic()
    expected_after_dialog = '"source":"server"' if after_dialog_count == 0 else '{"source":"dialog-setup"}'
    check("fetch finishes promptly after dialog-interrupted first page_mock setup",
          eventually(lambda: expected_after_dialog in js(dialog_tab, "document.getElementById('mock-out').textContent"), timeout=2)
          and (time.monotonic() - dialog_started) < 2)
    value(client.tool("page_mock", tabId=dialog_tab, action="clear"))
    check("dialog-interrupted setup tab closes cleanly", value(client.tool("tab_close", tabId=dialog_tab)).get("status") == "closed")

    # Windowless and sidebar tab close clean up cleanly.
    wl_mock = value(client.tool("tab_open", url=url + "/mock.html?mock-wl", windowless=True))["tabId"]
    value(client.tool("page_wait", tabId=wl_mock, selector="#mock-fetch-live", state="visible"))
    value(client.tool("page_mock", tabId=wl_mock, action="set", url="/api/mock-live", body='{"source":"wl-mock"}'))
    value(client.tool("page_click", tabId=wl_mock, selector="#mock-fetch-live", changes=False))
    check("windowless tab mocks requests",
          eventually(lambda: '{"source":"wl-mock"}' in js(wl_mock, "document.getElementById('mock-out').textContent")))
    check("windowless tab with active mock closes cleanly", value(client.tool("tab_close", tabId=wl_mock)).get("status") == "closed")
    value(client.tool("page_mock", tabId=mock_tab, action="set", url="/api/mock-live", body='{"source":"sidebar-close"}'))
    check("sidebar tab with active mock closes cleanly", value(client.tool("tab_close", tabId=mock_tab)).get("status") == "closed")
    check("closed mocked tab is no longer reachable", "No tab with that tabId" in failure(client.tool("page_mock", tabId=mock_tab, action="list")))

    # browser_headers: explicit domains, security guardrails, per-tab session isolation, rollback, side-scoped unredaction, no disk storage, clear.
    check("browser_headers set requires explicit domains",
          "domains is required" in failure(client.tool("browser_headers", action="set", requestHeaders={"X-Canary-Env": "canary-missing"})))
    check("browser_headers blocks forbidden transport, credential, and security headers on both sides",
          all("blocked" in failure(client.tool("browser_headers", action="set", domains=["*"], requestHeaders={h: "bad"}))
              for h in ("Cookie", "Host", "Origin", "Referer", "Sec-Fetch-Site", "sec-ch-ua"))
          and all("blocked" in failure(client.tool("browser_headers", action="set", domains=["*"], responseHeaders={h: "bad"}))
                  for h in ("Set-Cookie", "Content-Security-Policy", "Content-Security-Policy-Report-Only",
                            "Access-Control-Allow-Origin", "Access-Control-Allow-Credentials", "Access-Control-Expose-Headers",
                            "X-Frame-Options", "X-Content-Type-Options", "Permissions-Policy", "Strict-Transport-Security",
                            "Cross-Origin-Opener-Policy", "Cross-Origin-Embedder-Policy",
                            "Cross-Origin-Resource-Policy", "Clear-Site-Data", "Location", "Refresh")))
    hdr_set = value(client.tool(
        "browser_headers",
        action="set",
        id="e2e",
        domains=["*"],
        requestHeaders={"X-Canary-Env": "canary-e2e", "X-Custom-Secret": "dummy-req-secret"},
        responseHeaders={"X-Origin-Resp": "overridden"},
    ))
    check("browser_headers set confirms DNR apply synchronously",
          hdr_set.get("applied") is True and hdr_set.get("ruleCount") == 1, hdr_set)
    hdr_tab = value(client.tool("tab_open", url=url + "/index.html?hdr=1"))["tabId"]
    value(client.tool("page_wait", tabId=hdr_tab, url=url + "/index.html?hdr=1"))
    value(client.tool("page_network", tabId=hdr_tab))
    hdr_echo = js(hdr_tab, "fetch('/api/headers-echo?step=1').then(r => r.json())")
    check("browser_headers injects request header immediately without delay",
          isinstance(hdr_echo, dict) and hdr_echo.get("headers", {}).get("x-canary-env") == "canary-e2e", hdr_echo)
    hdr_reqs = eventually(lambda: [r for r in value(client.tool("page_network", tabId=hdr_tab))["requests"] if "/api/headers-echo?step=1" in r["url"]])
    hdr_detail = value(client.tool("page_network", tabId=hdr_tab, id=hdr_reqs[-1]["id"]))
    check("browser_headers overrides response header and unredacts only the side the agent set",
          hdr_detail.get("requestHeaders", {}).get("x-canary-env") == "canary-e2e"
          and hdr_detail.get("requestHeaders", {}).get("x-custom-secret") == "dummy-req-secret"
          and hdr_detail.get("responseHeaders", {}).get("x-origin-resp") == "overridden"
          and hdr_detail.get("responseHeaders", {}).get("x-custom-secret") == "…"
          and "hdr_test_secret" not in json.dumps(hdr_detail),
          hdr_detail)
    other_client = Client("preapproved-agent")
    try:
        # Split the affected tab with an unrelated agent's tab in the same window, and open both a 2nd normal
        # window and a Little Window so we verify per-pane / per-window banner scoping end to end.
        other_tab = value(other_client.tool("tab_open", url=url + "/index.html?hdr=other", splitWith=hdr_tab, select=True))["tabId"]
        value(other_client.tool("page_wait", tabId=other_tab, url=url + "/index.html?hdr=other"))
        other_echo = value(other_client.tool("page_evaluate", tabId=other_tab, expression="fetch('/api/headers-echo?step=other').then(r => r.json())"))["result"]["value"]
        other_resp = value(other_client.tool("page_evaluate", tabId=other_tab, expression="fetch('/api/headers-echo?step=other2').then(r => r.headers.get('x-origin-resp'))"))["result"]["value"]
        check("browser_headers rules stay scoped to the owning session's tabs",
              "x-canary-env" not in other_echo.get("headers", {}) and other_resp == "original",
              (other_echo, other_resp))

        def read_banner_state():
            marker = "headerBanner state: "
            before_lines = (folder / "browser.log").read_text(errors="replace").splitlines()
            before_count = sum(1 for ln in before_lines if marker in ln)
            command("cra://debug?headerBanner=state")
            def next_state():
                lines = [ln for ln in (folder / "browser.log").read_text(errors="replace").splitlines() if marker in ln]
                if len(lines) <= before_count:
                    return None
                return json.loads(lines[-1].split(marker, 1)[1])
            return eventually(next_state)

        command("cra://action/newWindow")
        # On screen first: until macOS lists the new window, a link from another app makes the first one the window in use,
        # and closeWindow below closed that one with the tab under test.
        eventually(lambda: len(read_banner_state().get("windows", [])) == 2)
        time.sleep(1)
        command(f"cra://debug?externalURL={url}/index.html?hdr=little")
        scoped_state = eventually(lambda: (lambda s: s if len(s.get("windows", [])) >= 2 and len(s.get("littleWindows", [])) >= 1 else None)(read_banner_state()))
        split_win = next((w for w in scoped_state["windows"] if any(p["tabId"] == hdr_tab for p in w["panes"])), None)
        other_wins = [w for w in scoped_state["windows"] if w is not split_win]
        hdr_pane = next((p for p in (split_win or {}).get("panes", []) if p["tabId"] == hdr_tab), None)
        other_pane = next((p for p in (split_win or {}).get("panes", []) if p["tabId"] == other_tab), None)
        check("header override banner scopes strictly to the affected split pane, never unrelated panes, windows, or Little Windows",
              hdr_pane is not None and hdr_pane.get("shown") == "banner" and hdr_pane.get("paused") is False and hdr_pane.get("inset") == 34
              and other_pane is not None and other_pane.get("shown") == "none" and other_pane.get("inset") == 0
              and all(p.get("shown") == "none" for w in other_wins for p in w.get("panes", []))
              and all(lw.get("shown") == "none" for lw in scoped_state.get("littleWindows", [])),
              scoped_state)

        # Close extra Little Window and 2nd normal window before continuing.
        command("cra://action/closeTab")
        command("cra://action/closeWindow")
        eventually(lambda: len(read_banner_state().get("windows", [])) == 1)

        # Pause header overrides for hdr_tab: strips DNR immediately, persists across reload, respects Pause on new `set`, and resumes cleanly.
        command(f"cra://debug?headerBanner=pause&tab={hdr_tab}")
        paused_state = eventually(lambda: (lambda s: s if any(p["tabId"] == hdr_tab and p.get("paused") is True for w in s["windows"] for p in w["panes"]) else None)(read_banner_state()))
        paused_pane = next(p for w in paused_state["windows"] for p in w["panes"] if p["tabId"] == hdr_tab)
        paused_list = value(client.tool("browser_headers", action="list"))
        check("pausing header overrides switches banner to paused state and reports paused in list",
              paused_pane.get("shown") == "banner" and paused_pane.get("paused") is True
              and "paused" in (paused_pane.get("text") or "").lower()
              and paused_list.get("paused") is True and paused_list.get("ruleCount") == 1,
              (paused_pane, paused_list))

        paused_echo = eventually(lambda: (lambda r: r if "x-canary-env" not in r.get("body", {}).get("headers", {}) and r.get("resp") == "original" else None)(
            js(hdr_tab, "fetch('/api/headers-echo?step=paused-1').then(async r => ({body: await r.json(), resp: r.headers.get('x-origin-resp')}))")))
        check("pausing header overrides immediately stops modifying request and response headers",
              paused_echo is not None, paused_echo)

        value(client.tool("page_history", tabId=hdr_tab, action="reload"))
        value(client.tool("page_wait", tabId=hdr_tab, url=url + "/index.html?hdr=1"))
        after_reload = js(hdr_tab, "fetch('/api/headers-echo?step=paused-reload').then(async r => ({body: await r.json(), resp: r.headers.get('x-origin-resp')}))")
        after_reload_state = read_banner_state()
        after_reload_pane = next(p for w in after_reload_state["windows"] for p in w["panes"] if p["tabId"] == hdr_tab)
        after_reload_list = value(client.tool("browser_headers", action="list"))
        check("paused header overrides persist across page reload without false conflicts",
              "x-canary-env" not in after_reload.get("body", {}).get("headers", {})
              and after_reload.get("resp") == "original"
              and after_reload_pane.get("paused") is True
              and after_reload_list.get("paused") is True
              and not after_reload_list.get("conflicts"),
              (after_reload, after_reload_pane, after_reload_list))

        set_while_paused = value(client.tool(
            "browser_headers",
            action="set",
            id="e2e-while-paused",
            domains=["*"],
            requestHeaders={"X-While-Paused": "saved-paused"},
        ))
        paused_after_set = js(hdr_tab, "fetch('/api/headers-echo?step=paused-set').then(r => r.json())")
        check("browser_headers set while paused saves rule without overriding user pause",
              set_while_paused.get("applied") is False and set_while_paused.get("paused") is True
              and "x-while-paused" not in paused_after_set.get("headers", {}),
              (set_while_paused, paused_after_set))

        command(f"cra://debug?headerBanner=dismiss&tab={hdr_tab}")
        dismissed_paused = eventually(lambda: (lambda s: s if any(p["tabId"] == hdr_tab and p.get("shown") == "strip" and p.get("paused") is True for w in s["windows"] for p in w["panes"]) else None)(read_banner_state()))
        command(f"cra://debug?headerBanner=expand&tab={hdr_tab}")
        expanded_paused = eventually(lambda: (lambda s: s if any(p["tabId"] == hdr_tab and p.get("shown") == "banner" and p.get("paused") is True for w in s["windows"] for p in w["panes"]) else None)(read_banner_state()))
        check("dismiss and expand preserve paused state on the scoped pane",
              dismissed_paused is not None and expanded_paused is not None, (dismissed_paused, expanded_paused))

        command(f"cra://debug?headerBanner=resume&tab={hdr_tab}")
        eventually(lambda: any(p["tabId"] == hdr_tab and p.get("paused") is False for w in read_banner_state()["windows"] for p in w["panes"]))
        resumed_echo = eventually(lambda: (lambda r: r if r.get("body", {}).get("headers", {}).get("x-canary-env") == "canary-e2e"
                                           and r.get("body", {}).get("headers", {}).get("x-while-paused") == "saved-paused"
                                           and r.get("resp") == "overridden" else None)(
            js(hdr_tab, "fetch('/api/headers-echo?step=resumed').then(async r => ({body: await r.json(), resp: r.headers.get('x-origin-resp')}))")))
        resumed_list = value(client.tool("browser_headers", action="list"))
        check("resuming header overrides re-enables all stored rules immediately",
              resumed_echo is not None and resumed_list.get("paused") is None, (resumed_echo, resumed_list))
        check("a request between Resume and Chromium having the rules back isn't reported as a conflict",
              not resumed_list.get("conflicts"), resumed_list)
        value(client.tool("browser_headers", action="clear", id="e2e-while-paused"))

        value(other_client.tool("tab_close", tabId=other_tab))
    finally:
        other_client.close()
    rules_file = profile / "NetworkFilters/rules.json"
    check("browser_headers rules are never written to NetworkFilters/rules.json",
          not rules_file.exists() or ("x-canary-env" not in rules_file.read_text() and "headerRules" not in rules_file.read_text()))
    # The header bridge talks only to Cra's own native hosts (children of the Cra process). Another
    # process of the same user, like this test, is dropped as it connects, before it can answer a
    # tab probe or be sent the sentinel (PR #1721).
    bridge_paths = [p for p in (Path(tempfile.gettempdir()) / f"cra-hdr-{process.pid}.sock",
                                *profile.rglob(f"hdr-{process.pid}.sock")) if p.exists()]
    check("the header bridge socket is there while rules are active", bool(bridge_paths), str(tempfile.gettempdir()))
    stranger = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    stranger.settimeout(5)
    try:
        stranger.connect(str(bridge_paths[0]))
        stranger_read = stranger.recv(4)
    except socket.timeout:
        stranger_read = "kept open"
    except ConnectionResetError:
        stranger_read = b""
    finally:
        stranger.close()
    check("the header bridge drops a same-user process that Cra didn't start", stranger_read == b"", repr(stranger_read))
    bad_err = failure(client.tool("browser_headers", action="set", id="bad-filter", domains=["*"], urlFilter="||*", requestHeaders={"X-Bad": "1"}))
    hdr_list = value(client.tool("browser_headers", action="list"))
    check("browser_headers rolls back a rejected DNR rule and preserves existing rules",
          bool(bad_err) and [r["id"] for r in hdr_list.get("rules", [])] == ["e2e"] and not hdr_list.get("conflicts"),
          (bad_err, hdr_list))
    hdr_clear = value(client.tool("browser_headers", action="clear"))
    check("browser_headers clear confirms removal",
          hdr_clear.get("applied") is True and hdr_clear.get("ruleCount") == 0, hdr_clear)
    value(client.tool("page_network", tabId=hdr_tab, clear=True))
    hdr_after_clear = js(hdr_tab, "fetch('/api/headers-echo?step=2').then(async r => ({body: await r.json(), resp: r.headers.get('x-origin-resp')}))")
    hdr_after_reqs = eventually(lambda: [r for r in value(client.tool("page_network", tabId=hdr_tab))["requests"] if "/api/headers-echo?step=2" in r["url"]])
    hdr_after_detail = value(client.tool("page_network", tabId=hdr_tab, id=hdr_after_reqs[-1]["id"]))
    check("cleared browser_headers stops injecting, restores origin response header, and resumes redaction",
          "x-canary-env" not in hdr_after_clear.get("body", {}).get("headers", {})
          and hdr_after_clear.get("resp") == "original"
          and hdr_after_detail.get("responseHeaders", {}).get("x-origin-resp") == "…",
          (hdr_after_clear, hdr_after_detail))
    check("browser_headers test tab closes cleanly", value(client.tool("tab_close", tabId=hdr_tab)).get("status") == "closed")

    # Opt-in pre-navigation capture on tab_open (normal, split, and windowless clean+viewport) and page_navigate.
    cap_open = value(client.tool("tab_open", url=url + "/pre-capture-redirect?token=start_secret", captureNetwork=True))
    cap_tab = cap_open["tabId"]
    value(client.tool("page_wait", tabId=cap_tab, selector="#sub-status", text="sub-loaded"))
    cap_list = eventually(lambda: (lambda r: r if any("/pre-capture-data.json" in x["url"] and x.get("state") is None for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=cap_tab))))
    cap_reqs = cap_list["requests"]
    doc_req = next((r for r in cap_reqs if r["type"] == "Document" and "/pre-capture-page" in r["url"]), None)
    sub_req = next((r for r in cap_reqs if "/pre-capture-sub.js" in r["url"]), None)
    data_req = next((r for r in cap_reqs if "/pre-capture-data.json" in r["url"]), None)
    cap_serialized = json.dumps(cap_list)
    check("tab_open(captureNetwork=true) captures initial 302 redirect document and subresources without Capture started note",
          cap_open.get("captureNetwork") is True and "note" not in cap_list
          and doc_req is not None and doc_req.get("status") == "302 → 200"
          and "token=…" in doc_req["url"] and sub_req is not None and data_req is not None
          and all(s not in cap_serialized for s in ("start_secret", "redir_secret", "sub_secret", "fetch_secret")),
          cap_list)
    doc_detail = value(client.tool("page_network", tabId=cap_tab, id=doc_req["id"]))
    data_detail = value(client.tool("page_network", tabId=cap_tab, id=data_req["id"], body=True))
    check("tab_open(captureNetwork=true) captures redirect chain and redacted response bodies when scripts allowed",
          len(doc_detail.get("redirects", [])) == 1 and doc_detail["redirects"][0].get("status") == 302
          and "redir_cookie_secret" not in json.dumps(doc_detail) and "redir_secret" not in json.dumps(doc_detail)
          and "hello-pre-capture" in data_detail.get("responseBody", "")
          and "json_pw_secret" not in data_detail.get("responseBody", "")
          and "json_tok_secret" not in data_detail.get("responseBody", ""),
          {"doc": doc_detail, "data": data_detail})
    command("cra://debug?mcpScripts=off")
    eventually(lambda: not any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    refused_body = failure(client.tool("page_network", tabId=cap_tab, id=data_req["id"], body=True))
    header_only = value(client.tool("page_network", tabId=cap_tab, id=data_req["id"]))
    command("cra://debug?mcpScripts=on")
    eventually(lambda: any(t["name"] == "page_evaluate" for t in client.call("tools/list")["result"]["tools"]))
    check("pre-captured tab enforces allowsScripts on body=true while keeping header inspection",
          "Let agents run JavaScript in pages" in refused_body and "responseBody" not in header_only and header_only.get("id") == data_req["id"],
          {"refused": refused_body, "header_only": header_only})

    split_cap = value(client.tool("tab_open", url=url + "/pre-capture-page?token=split_cap_secret", splitWith=cap_tab, captureNetwork=True))
    split_cap_tab = split_cap["tabId"]
    value(client.tool("page_wait", tabId=split_cap_tab, selector="#sub-status", text="sub-loaded"))
    split_cap_list = eventually(lambda: (lambda r: r if any("/pre-capture-data.json" in x["url"] and x.get("state") is None for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=split_cap_tab))))
    check("splitWith tab_open(captureNetwork=true) captures initial load without Capture started note",
          split_cap.get("captureNetwork") is True and bool(split_cap.get("splitId"))
          and "note" not in split_cap_list and any(r["type"] == "Document" for r in split_cap_list["requests"])
          and "split_cap_secret" not in json.dumps(split_cap_list),
          {"open": split_cap, "list": split_cap_list})
    value(client.tool("tab_close", tabId=split_cap_tab))
    value(client.tool("tab_close", tabId=cap_tab))

    time.sleep(1.3)
    before_spare_log = len((folder / "browser.log").read_text(errors="replace"))
    spare_cap = value(client.tool("tab_open", url=url + "/pre-capture-redirect?via=spare&token=spare_secret", select=True, captureNetwork=True))
    spare_cap_tab = spare_cap["tabId"]
    value(client.tool("page_wait", tabId=spare_cap_tab, selector="#sub-status", text="sub-loaded"))
    spare_list = eventually(lambda: (lambda r: r if any("/pre-capture-data.json" in x["url"] and x.get("state") is None for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=spare_cap_tab))))
    spare_doc = next((r for r in spare_list["requests"] if r["type"] == "Document" and r.get("status") == "302 → 200"), None)
    spare_doc_detail = value(client.tool("page_network", tabId=spare_cap_tab, id=spare_doc["id"])) if spare_doc else {}
    spare_log_slice = (folder / "browser.log").read_text(errors="replace")[before_spare_log:]
    check("spare-page select=true tab_open(captureNetwork=true) uses spare and captures initial 302 redirect and subresources without Capture started note",
          "takes a spare page" in spare_log_slice
          and spare_cap.get("captureNetwork") is True and spare_cap.get("selected") is True
          and "note" not in spare_list and spare_doc is not None
          and any("/pre-capture-redirect?via=spare" in h.get("url", "") for h in spare_doc_detail.get("redirects", []))
          and any("/pre-capture-sub.js" in r["url"] for r in spare_list["requests"])
          and any("/pre-capture-data.json" in r["url"] for r in spare_list["requests"])
          and "spare_secret" not in json.dumps({"list": spare_list, "detail": spare_doc_detail}),
          {"log": spare_log_slice, "open": spare_cap, "list": spare_list, "detail": spare_doc_detail})
    value(client.tool("tab_close", tabId=spare_cap_tab))

    wl_cap = value(client.tool("tab_open", url=url + "/pre-capture-page?token=wl_secret",
                               windowless=True, clean=True, width=390, height=844, deviceScaleFactor=2, mobile=True, captureNetwork=True))
    wl_tab = wl_cap["tabId"]
    value(client.tool("page_wait", tabId=wl_tab, selector="#sub-status", text="sub-loaded"))
    wl_list = eventually(lambda: (lambda r: r if any("/pre-capture-data.json" in x["url"] and x.get("state") is None for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=wl_tab))))
    wl_load_size = js(wl_tab, "window.loadSize")
    check("windowless clean+viewport tab_open(captureNetwork=true) applies viewport before load and captures initial load",
          wl_cap.get("windowless") is True and wl_cap.get("clean") is True and wl_cap.get("captureNetwork") is True
          and wl_cap.get("viewport") == {"width": 390, "height": 844, "deviceScaleFactor": 2, "mobile": True}
          and wl_load_size == [390, 844]
          and "note" not in wl_list
          and any(r["type"] == "Document" and "/pre-capture-page" in r["url"] for r in wl_list["requests"])
          and any("/pre-capture-data.json" in r["url"] for r in wl_list["requests"])
          and "wl_secret" not in json.dumps(wl_list),
          {"open": wl_cap, "loadSize": wl_load_size, "list": wl_list})
    value(client.tool("tab_close", tabId=wl_tab))

    nav_tab = value(client.tool("tab_open", url=url + "/index.html?initial=1"))["tabId"]
    value(client.tool("page_wait", tabId=nav_tab, url=url + "/index.html?initial=1"))
    plain_nav = value(client.tool("page_navigate", tabId=nav_tab, url=url + "/index.html?still-off"))
    value(client.tool("page_wait", tabId=nav_tab, url=url + "/index.html?still-off"))
    not_started = failure(client.tool("page_network", tabId=nav_tab, id=1))
    check("tab_open and page_navigate without captureNetwork preserve zero-overhead not-started state",
          "captureNetwork" not in plain_nav and "hasn't started" in not_started,
          {"plain_nav": plain_nav, "not_started": not_started})
    cap_nav = value(client.tool("page_navigate", tabId=nav_tab, url=url + "/pre-capture-nav-2?token=nav2_secret", captureNetwork=True))
    value(client.tool("page_wait", tabId=nav_tab, selector="#sub-status", text="sub-loaded"))
    nav2_list = eventually(lambda: (lambda r: r if any("/pre-capture-data.json" in x["url"] and x.get("state") is None for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=nav_tab))))
    check("page_navigate(captureNetwork=true) starts capture before navigation without Capture started note",
          cap_nav.get("captureNetwork") is True and "note" not in nav2_list
          and any(r["type"] == "Document" and "/pre-capture-nav-2" in r["url"] for r in nav2_list["requests"])
          and any("/pre-capture-sub.js" in r["url"] for r in nav2_list["requests"])
          and not any("/index.html" in r["url"] for r in nav2_list["requests"])
          and "nav2_secret" not in json.dumps(nav2_list),
          {"cap_nav": cap_nav, "list": nav2_list})
    keep_nav = value(client.tool("page_navigate", tabId=nav_tab, url=url + "/pre-capture-nav-3?token=nav3_secret"))
    value(client.tool("page_wait", tabId=nav_tab, selector="#nav3"))
    nav3_list = eventually(lambda: (lambda r: r if any("/pre-capture-nav-3" in x["url"] and x.get("state") is None for x in r["requests"]) else None)(
        value(client.tool("page_network", tabId=nav_tab))))
    check("page_navigate without captureNetwork preserves existing capture",
          "captureNetwork" not in keep_nav and "note" not in nav3_list
          and any("/pre-capture-nav-2" in r["url"] for r in nav3_list["requests"])
          and any("/pre-capture-nav-3" in r["url"] for r in nav3_list["requests"])
          and "nav3_secret" not in json.dumps(nav3_list),
          {"keep_nav": keep_nav, "list": nav3_list})
    value(client.tool("tab_close", tabId=nav_tab))

    # Opt-in nativeResolution screenshots: default stays <=1280 JPEG, native captures unscaled Retina
    # backing pixels with accurate x/y mapping, oversized pixels/payloads refuse cleanly, zero disk writes.
    def png_size(data):
        assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
        return struct.unpack(">II", data[16:24])

    def jpeg_size(data):
        assert data[:2] == b"\xff\xd8", "not a JPEG"
        i = 2
        while i < len(data):
            assert data[i] == 0xFF
            while i < len(data) and data[i] == 0xFF:
                i += 1
            marker = data[i]
            i += 1
            if marker == 0x01 or 0xD0 <= marker <= 0xD8:
                continue
            length = struct.unpack(">H", data[i:i + 2])[0]
            if marker in (0xC0, 0xC1, 0xC2):
                h, w = struct.unpack(">HH", data[i + 3:i + 7])
                return w, h
            i += length
        raise AssertionError("no SOF marker in JPEG")

    native_tab = value(client.tool("tab_open", url=url + "/native-screenshot", windowless=True, width=700, height=400, deviceScaleFactor=2))["tabId"]
    value(client.tool("page_wait", tabId=native_tab, selector="#native-btn", state="visible"))
    def_shot = client.tool("page_screenshot", tabId=native_tab)["result"]
    def_bytes = base64.b64decode(def_shot["content"][0]["data"])
    def_meta = json.loads(def_shot["content"][1]["text"])
    check("default page_screenshot stays <= 1280px JPEG",
          not def_shot["isError"] and def_shot["content"][0]["mimeType"] == "image/jpeg"
          and jpeg_size(def_bytes) == (700, 400) and def_meta["width"] == 700 and def_meta["height"] == 400
          and max(jpeg_size(def_bytes)) <= 1280,
          def_meta)

    wide_tab = value(client.tool("tab_open", url=url + "/native-screenshot", windowless=True, width=1600, height=900, deviceScaleFactor=2))["tabId"]
    value(client.tool("page_wait", tabId=wide_tab, selector="#native-btn", state="visible"))
    wide_def = client.tool("page_screenshot", tabId=wide_tab)["result"]
    wide_def_bytes = base64.b64decode(wide_def["content"][0]["data"])
    wide_def_meta = json.loads(wide_def["content"][1]["text"])
    check("wide viewport default page_screenshot stays capped at <= 1280px JPEG",
          not wide_def["isError"] and wide_def["content"][0]["mimeType"] == "image/jpeg"
          and jpeg_size(wide_def_bytes) == (1280, 720) and wide_def_meta["width"] == 1280 and wide_def_meta["height"] == 720,
          wide_def_meta)
    value(client.tool("tab_close", tabId=wide_tab))

    nat_shot = client.tool("page_screenshot", tabId=native_tab, nativeResolution=True)["result"]
    nat_bytes = base64.b64decode(nat_shot["content"][0]["data"])
    nat_meta = json.loads(nat_shot["content"][1]["text"])
    check("nativeResolution=true returns unscaled 1400x800 PNG on 700x400@2x page",
          not nat_shot["isError"] and nat_shot["content"][0]["mimeType"] == "image/png"
          and png_size(nat_bytes) == (1400, 800) and nat_meta["width"] == 1400 and nat_meta["height"] == 800
          and "0.5" in nat_meta["coordinates"],
          nat_meta)

    nat_jpg = client.tool("page_screenshot", tabId=native_tab, nativeResolution=True, format="jpeg")["result"]
    nat_jpg_bytes = base64.b64decode(nat_jpg["content"][0]["data"])
    nat_jpg_meta = json.loads(nat_jpg["content"][1]["text"])
    check("nativeResolution=true with format=jpeg returns unscaled 1400x800 JPEG",
          not nat_jpg["isError"] and nat_jpg["content"][0]["mimeType"] == "image/jpeg"
          and jpeg_size(nat_jpg_bytes) == (1400, 800) and nat_jpg_meta["width"] == 1400 and nat_jpg_meta["height"] == 800,
          nat_jpg_meta)

    # Center of #native-btn (left:420, top:240, width:160, height:80) is CSS (500, 280) -> native 2x (1000, 560).
    value(client.tool("page_click", tabId=native_tab, x=1000, y=560))
    check("page_click x/y on native viewport screenshot maps accurately",
          js(native_tab, "window.nativeClicked") == 1)

    nat_elem = client.tool("page_screenshot", tabId=native_tab, selector="#native-card", nativeResolution=True)["result"]
    nat_elem_bytes = base64.b64decode(nat_elem["content"][0]["data"])
    nat_elem_meta = json.loads(nat_elem["content"][1]["text"])
    check("nativeResolution=true element crop returns unscaled 400x240 PNG without overwriting viewport scale",
          not nat_elem["isError"] and nat_elem["content"][0]["mimeType"] == "image/png"
          and png_size(nat_elem_bytes) == (400, 240) and nat_elem_meta["width"] == 400 and nat_elem_meta["height"] == 240
          and "Not for x/y input" in nat_elem_meta["coordinates"],
          nat_elem_meta)
    value(client.tool("page_click", tabId=native_tab, x=1000, y=560))
    check("viewport native scale survives element native screenshot",
          js(native_tab, "window.nativeClicked") == 2)
    value(client.tool("tab_close", tabId=native_tab))

    # Succeeding fullPage and beyond-viewport selector/ref native captures via CDP clip (cdpScale=1.0),
    # confirming viewport screenshotScale / x,y click mapping stays intact after both clipped captures.
    clip_tab = value(client.tool("tab_open", url=url + "/native-clipped", windowless=True, width=400, height=300, deviceScaleFactor=2))["tabId"]
    value(client.tool("page_wait", tabId=clip_tab, selector="#clip-vp-btn", state="visible"))
    clip_vp = client.tool("page_screenshot", tabId=clip_tab, nativeResolution=True)["result"]
    clip_vp_bytes = base64.b64decode(clip_vp["content"][0]["data"])
    check("nativeResolution viewport establishes 2x coordinate scale on 400x300@2x clipped fixture",
          not clip_vp["isError"] and png_size(clip_vp_bytes) == (800, 600))

    full_nat = client.tool("page_screenshot", tabId=clip_tab, fullPage=True, nativeResolution=True)["result"]
    full_nat_bytes = base64.b64decode(full_nat["content"][0]["data"])
    full_nat_meta = json.loads(full_nat["content"][1]["text"])
    check("nativeResolution fullPage succeeds at 800x1640 PNG via CDP clip",
          not full_nat["isError"] and full_nat["content"][0]["mimeType"] == "image/png"
          and png_size(full_nat_bytes) == (800, 1640)
          and full_nat_meta["width"] == 800 and full_nat_meta["height"] == 1640
          and "Not for x/y input" in full_nat_meta["coordinates"],
          full_nat_meta)

    sel_beyond = client.tool("page_screenshot", tabId=clip_tab, selector="#tall-below-fold", nativeResolution=True)["result"]
    sel_beyond_bytes = base64.b64decode(sel_beyond["content"][0]["data"])
    sel_beyond_meta = json.loads(sel_beyond["content"][1]["text"])
    check("nativeResolution beyond-viewport selector succeeds at 360x840 PNG via CDP clip",
          not sel_beyond["isError"] and sel_beyond["content"][0]["mimeType"] == "image/png"
          and png_size(sel_beyond_bytes) == (360, 840)
          and sel_beyond_meta["width"] == 360 and sel_beyond_meta["height"] == 840
          and "Not for x/y input" in sel_beyond_meta["coordinates"],
          sel_beyond_meta)

    clip_snap = value(client.tool("page_snapshot", tabId=clip_tab))["elements"]
    beyond_ref = next(e["ref"] for e in clip_snap if e.get("name") == "Beyond Fold Ref" and e.get("ref"))
    ref_beyond = client.tool("page_screenshot", tabId=clip_tab, ref=beyond_ref, nativeResolution=True)["result"]
    ref_beyond_bytes = base64.b64decode(ref_beyond["content"][0]["data"])
    ref_beyond_meta = json.loads(ref_beyond["content"][1]["text"])
    check("nativeResolution beyond-viewport ref succeeds at 280x720 PNG via CDP clip",
          not ref_beyond["isError"] and ref_beyond["content"][0]["mimeType"] == "image/png"
          and png_size(ref_beyond_bytes) == (280, 720)
          and ref_beyond_meta["width"] == 280 and ref_beyond_meta["height"] == 720
          and "Not for x/y input" in ref_beyond_meta["coordinates"],
          ref_beyond_meta)

    # Scroll back to top and click #clip-vp-btn using native 2x coordinates (520, 340) without taking a new viewport screenshot.
    js(clip_tab, "scrollTo(0, 0); true")
    eventually(lambda: js(clip_tab, "window.scrollY") == 0)
    value(client.tool("page_click", tabId=clip_tab, x=520, y=340))
    check("viewport native screenshotScale stays unchanged after fullPage and beyond-viewport native captures",
          js(clip_tab, "window.clipVpClicked") == 1)
    value(client.tool("tab_close", tabId=clip_tab))

    oversize_px_tab = value(client.tool("tab_open", url=url + "/native-oversize-pixels", windowless=True, width=700, height=400, deviceScaleFactor=2))["tabId"]
    value(client.tool("page_wait", tabId=oversize_px_tab, selector="#giant", state="visible"))
    over_px = client.tool("page_screenshot", tabId=oversize_px_tab, fullPage=True, nativeResolution=True)["result"]
    over_px_text = over_px["content"][0]["text"]
    check("nativeResolution oversized pixel rejection returns actionable isError without crashing",
          over_px["isError"] is True and "16384" in over_px_text and "nativeResolution" in over_px_text,
          over_px)
    value(client.tool("tab_close", tabId=oversize_px_tab))

    oversize_vp_tab = value(client.tool("tab_open", url=url + "/native-screenshot", windowless=True, width=4096, height=4096, deviceScaleFactor=4))["tabId"]
    value(client.tool("page_wait", tabId=oversize_vp_tab, selector="#native-btn", state="visible"))
    over_vp = client.tool("page_screenshot", tabId=oversize_vp_tab, nativeResolution=True)["result"]
    over_vp_text = over_vp["content"][0]["text"]
    check("nativeResolution viewport precheck rejects 4096x4096@4x before capture",
          over_vp["isError"] is True and "16384\u00d716384 px" in over_vp_text and "16 MP" in over_vp_text,
          over_vp)
    value(client.tool("tab_close", tabId=oversize_vp_tab))

    oversize_bytes_tab = value(client.tool("tab_open", url=url + "/native-oversize-payload", windowless=True, width=600, height=500, deviceScaleFactor=2))["tabId"]
    eventually(lambda: js(oversize_bytes_tab, "window.noiseReady === true") is True)
    over_bytes = client.tool("page_screenshot", tabId=oversize_bytes_tab, nativeResolution=True)["result"]
    over_bytes_text = over_bytes["content"][0]["text"]
    check("nativeResolution oversized byte payload returns actionable isError",
          over_bytes["isError"] is True and "inline response limit" in over_bytes_text and "omit nativeResolution" in over_bytes_text,
          over_bytes)
    after_over_tabs = value(client.tool("tabs_list"))
    after_over_default = client.tool("page_screenshot", tabId=oversize_bytes_tab)["result"]
    check("connection and default screenshot survive oversized nativeResolution payload rejection",
          isinstance(after_over_tabs, list) and not after_over_default["isError"]
          and after_over_default["content"][0]["mimeType"] == "image/jpeg"
          and max(jpeg_size(base64.b64decode(after_over_default["content"][0]["data"]))) <= 1280,
          after_over_default)
    value(client.tool("tab_close", tabId=oversize_bytes_tab))

    exports_dir = profile / "mcp-exports"
    export_refused = client.tool("page_screenshot", tabId=tab, nativeResolution=True, export=True)
    check("nativeResolution never writes to disk and export=true still returns -32602",
          export_refused.get("error", {}).get("code") == -32602
          and not any(exports_dir.glob("*.png")) and not any(exports_dir.glob("*.jpg")) and not any(exports_dir.glob("*.jpeg")),
          export_refused)

    # Site notes: kept per site, shown at the top of snapshots.
    value(client.tool("site_notes", action="set", tabId=tab, text="The fixture's search form submits on Enter."))
    noted = value(client.tool("page_snapshot", tabId=tab, interactive=True))
    check("a snapshot starts with the site's notes", "submits on Enter" in noted.get("notes", {}).get("text", ""), noted.get("notes"))
    value(client.tool("site_notes", action="append", site="127.0.0.1:" + str(servers[0].server_port), text="Second line."))
    got = value(client.tool("site_notes", action="get", site="127.0.0.1:" + str(servers[0].server_port)))
    check("notes append and read back", got["notes"] == "The fixture's search form submits on Enter.\nSecond line.")
    check("notes are listed", any(n["site"] == "127.0.0.1:" + str(servers[0].server_port) for n in value(client.tool("site_notes", action="list"))["sites"]))
    check("a path isn't a site", "needs a site" in failure(client.tool("site_notes", action="get", site="../../etc")))
    value(client.tool("site_notes", action="delete", tabId=tab))

    # History: off until the user turns it on.
    check("history_search is off by default", "history_search is off" in failure(client.tool("history_search", query="agent fixture")))
    command("cra://debug?mcpHistory=on")
    found = eventually(lambda: (lambda r: r if not r["result"]["isError"] and value(r)["count"] else None)(client.tool("history_search", query="agent fixture")))
    check("history_search finds visited pages", any("agent.html" in e["url"] for e in value(found)["entries"]))
    command("cra://debug?mcpHistory=off")

    # Organizing tabs like the sidebar does.
    spare = value(client.tool("tab_open", url=url + "/index.html?spare"))["tabId"]
    value(client.tool("page_wait", tabId=spare))
    value(client.tool("tab_move", tabId=spare, section="pinned"))
    row = lambda: next(t for t in value(client.tool("tabs_list")) if t["id"] == spare)
    check("tab_move pins a tab", row()["section"] == "pinned")
    value(client.tool("folder_create", name="Agent work", tabIds=[spare]))
    check("folder_create puts tabs in a new folder", row().get("folder") == "Agent work")
    search = value(client.tool("tabs_search", query="spare", folder="Agent work"))
    check("tabs_search filters by folder", search["count"] == 1 and search["tabs"][0]["id"] == spare)
    value(client.tool("tab_update", tabId=spare, title="Renamed by agent", muted=True))
    check("tab_update renames", row()["title"] == "Renamed by agent")
    value(client.tool("tab_update", tabId=spare, sleep=True))
    check("tab_update puts a hidden tab to sleep", not row()["loaded"])
    value(client.tool("tab_update", tabId=spare, sleep=False))
    check("and wakes it in the background", eventually(lambda: row()["loaded"]))
    value(client.tool("tab_move", tabId=spare, section="today"))
    check("tab_move unpins it again", row()["section"] == "today" and "folder" not in row())
    check("tab_move names the spaces when one isn't found", "Spaces:" in failure(client.tool("tab_move", tabId=spare, space="Nowhere")))
    origin = row()
    check("tab_move atomic test starts outside Agent Split", origin["space"] != "Agent Split", origin)
    check("tab_move to another space with a missing folder leaves the tab put",
          "No folder is called Missing folder" in failure(client.tool("tab_move", tabId=spare, space="Agent Split", folder="Missing folder"))
          and (row()["space"], row()["section"], row().get("folder")) == (origin["space"], origin["section"], origin.get("folder")),
          row())
    check("tab_move with self as after leaves space and section unchanged",
          "another tab" in failure(client.tool("tab_move", tabId=spare, space="Agent Split", section="pinned", after=spare))
          and (row()["space"], row()["section"], row().get("folder")) == (origin["space"], origin["section"], origin.get("folder")),
          row())
    check("tab_move with uppercase self UUID as after leaves folder unchanged",
          "another tab" in failure(client.tool("tab_move", tabId=spare, folder="Agent work", after=spare.upper()))
          and (row()["space"], row()["section"], row().get("folder")) == (origin["space"], origin["section"], origin.get("folder")),
          row())
    # promise: #2133
    # Folders an agent makes can be renamed and deleted; a delete never archives the user's tabs unasked.
    value(client.tool("tab_move", tabId=spare, folder="Agent work"))
    check("folder_rename renames", value(client.tool("folder_rename", folder="Agent work", name="Agent done"))["folder"] == "Agent done" and row().get("folder") == "Agent done")
    check("folder_delete refuses a folder that holds tabs", "moveTabsToToday" in failure(client.tool("folder_delete", folder="Agent done")) and row().get("folder") == "Agent done")
    gone = value(client.tool("folder_delete", folder="Agent done", moveTabsToToday=True))
    check("folder_delete moves its tabs to Today, open", gone["movedToToday"] == 1 and row()["section"] == "today" and "folder" not in row() and row()["loaded"])
    check("the folder is gone", "No folder is called Agent done" in failure(client.tool("folder_rename", folder="Agent done", name="x")))

    # Pages can't tell an agent is there. (Console capture's Runtime domain stays off until asked;
    # Chromium 156 no longer reads the Error.stack bait pages once used to spot it, so it isn't checked.)
    probe = value(client.tool("tab_open", url=url + "/probe.html"))["tabId"]
    value(client.tool("page_wait", tabId=probe, selector="#button", state="visible"))
    time.sleep(.5)
    loaded = js(probe, "probe.mutations")  # what the page and Cra did while it loaded
    value(client.tool("page_snapshot", tabId=probe))
    value(client.tool("page_click", tabId=probe, selector="#button"))
    value(client.tool("page_fill", tabId=probe, selector="#field", text="hello"))
    value(client.tool("page_read", tabId=probe))
    value(client.tool("page_styles", tabId=probe, selector="#button", properties=["display"], box=True))
    assert not client.tool("page_screenshot", tabId=probe)["result"]["isError"]
    before_capture_1 = failure(client.tool("page_console", tabId=probe, id=1))
    before_capture_2 = failure(client.tool("page_console", tabId=probe, id=1))
    net_before_capture = failure(client.tool("page_network", tabId=probe, id=1))
    check("page_console and page_network with id before capture refuse without starting domains",
          "hasn't started" in before_capture_1 and "hasn't started" in before_capture_2
          and "hasn't started" in net_before_capture,
          [before_capture_1, before_capture_2, net_before_capture])
    time.sleep(.5)
    seen = js(probe, "({webdriver: probe.webdriver, mutations: probe.mutations, globals: probe.newGlobals(), clicks: probe.clicks})")
    check("pages see no automation: webdriver, globals or DOM changes", seen["webdriver"] is False and seen["mutations"] == loaded
          and seen["globals"] == [] and seen["clicks"] == 1, seen)
    value(client.tool("tab_close", tabId=probe))
    w_probe = value(client.tool("tab_open", url=url + "/probe.html", windowless=True))["tabId"]
    value(client.tool("page_wait", tabId=w_probe, selector="#button", state="visible"))
    time.sleep(.5)
    w_loaded = js(w_probe, "probe.mutations")
    value(client.tool("page_viewport", tabId=w_probe, width=390, height=844, deviceScaleFactor=3, mobile=True, colorScheme="dark"))
    value(client.tool("page_viewport", tabId=w_probe, colorScheme="light"))
    value(client.tool("page_viewport", tabId=w_probe, colorScheme="no-preference"))
    value(client.tool("page_viewport", tabId=w_probe, reset=True))
    time.sleep(.5)
    w_seen = js(w_probe, "({webdriver: probe.webdriver, mutations: probe.mutations, globals: probe.newGlobals()})")
    check("page_viewport on a windowless probe leaves no webdriver, globals or DOM mutations",
          w_seen["webdriver"] is False and w_seen["mutations"] == w_loaded and w_seen["globals"] == [], w_seen)
    value(client.tool("tab_close", tabId=w_probe))

    # Only web pages: a browser or extension page in the sidebar is listed but out of reach.
    command("cra://open?url=chrome://version&background=1")
    browser_page = eventually(lambda: next((t for t in value(client.tool("tabs_list")) if t["url"].startswith("chrome://")), None))
    check("a browser page is marked as not a web page", browser_page.get("webPage") is False)
    check("agents can't work in browser pages", "isn't a web page" in failure(client.tool("page_read", tabId=browser_page["id"])))

    # A sleeping tab wakes in the background for the request that needs it.
    sleepy = value(client.tool("tab_open", url=url + "/index.html?sleepy"))["tabId"]
    value(client.tool("page_wait", tabId=sleepy))
    time.sleep(2.5)
    with commands.open("a") as file:
        file.write("cra://debug?sleepTabs=1\n")
    eventually(lambda: not next(t for t in value(client.tool("tabs_list")) if t["id"] == sleepy)["loaded"])
    woken = client.tool("page_read", tabId=sleepy)
    check("a sleeping tab wakes for the request that needs it", "MCP" in value(woken)["text"] and next(t for t in value(client.tool("tabs_list")) if t["id"] == sleepy)["loaded"])
    value(client.tool("tab_close", tabId=sleepy))

    # Clicking window.open / target=_blank in windowless or background agent tabs must never ask macOS
    # to bring Cra to the foreground (nor spawn stray sidebar tabs from a windowless page).
    def set_shows_work(mode):
        marker = "mcp shows work: " + mode
        before_count = (folder / "browser.log").read_text(errors="replace").count(marker)
        command("cra://debug?mcpShowsWork=" + mode)
        eventually(lambda: (folder / "browser.log").read_text(errors="replace").count(marker) > before_count)

    popup_triggers = [
        ("#btn-open", "window.open", "from=open"),
        ("#btn-popup", "window.open with features", "from=popup"),
        ("#link-blank", "target=_blank", "from=blank"),
    ]
    for clean_mode, mode_label in ((False, "windowless"), (True, "clean windowless")):
        wl_popup = value(client.tool("tab_open", url=url + "/popup-launcher", windowless=True, clean=clean_mode))["tabId"]
        value(client.tool("page_wait", tabId=wl_popup, selector="#btn-open"))
        tabs_before = {t["id"] for t in value(client.tool("tabs_list"))}
        for selector, trigger_label, _ in popup_triggers:
            before = activations()
            value(client.tool("page_click", tabId=wl_popup, selector=selector))
            time.sleep(.3)
            activation_check(f"{mode_label} {trigger_label} never asks to bring Cra forward", lambda b, a: a == b, before)
        check(f"{mode_label} popup clicks create no sidebar tabs",
              {t["id"] for t in value(client.tool("tabs_list"))} == tabs_before)
        value(client.tool("tab_close", tabId=wl_popup))

    value(client.tool("tab_show", tabId=user_tab))
    set_shows_work("behind")
    bg_popup = value(client.tool("tab_open", url=url + "/popup-launcher", select=False))["tabId"]
    value(client.tool("page_wait", tabId=bg_popup, selector="#btn-open"))
    seen_bg_tabs = {t["id"] for t in value(client.tool("tabs_list"))}
    bg_spawned = []
    for selector, trigger_label, expected_query in popup_triggers:
        before = activations()
        value(client.tool("page_click", tabId=bg_popup, selector=selector))
        spawned_id = eventually(lambda q=expected_query: next(
            (t["id"] for t in value(client.tool("tabs_list"))
             if t["id"] not in seen_bg_tabs and q in t.get("url", "")),
            None,
        ))
        seen_bg_tabs.add(spawned_id)
        bg_spawned.append(spawned_id)
        activation_check(f"background agent tab {trigger_label} never asks to bring Cra forward", lambda b, a: a == b, before)
    check("background agent tab opened all 3 popups", len(bg_spawned) == 3, bg_spawned)
    check("background agent tab popups keep the user's tab selected",
          next(t for t in value(client.tool("tabs_list")) if t["id"] == user_tab).get("selected"))

    # End-to-end window.focus() and popup.focus() checks under both showsWork=behind and default showsWork=off:
    # neither the hidden agent tab nor a pop-up it spawned (outside workingState) may steal selection or activate Cra.
    for focus_mode in ("behind", "off"):
        set_shows_work(focus_mode)
        for selector, focus_label in (("#btn-focus", "window.focus()"), ("#btn-focus-popup", "popup.focus()")):
            before = activations()
            kept_marker = "kept behind for agent"
            before_kept = (folder / "browser.log").read_text(errors="replace").count(kept_marker)
            value(client.tool("page_click", tabId=bg_popup, selector=selector))
            if selector == "#btn-focus-popup":
                check(f"{focus_mode} {focus_label} is suppressed by keepsActivationBehind",
                      eventually(lambda n=before_kept: (folder / "browser.log").read_text(errors="replace").count(kept_marker) > n, 5))
            else:
                time.sleep(.3)
            activation_check(f"{focus_mode} background agent tab {focus_label} never asks to bring Cra forward",
                             lambda b, a: a == b, before)
            check(f"{focus_mode} {focus_label} keeps the user's tab selected",
                  next(t for t in value(client.tool("tabs_list")) if t["id"] == user_tab).get("selected"))

    for spawned_id in bg_spawned:
        value(client.tool("tab_close", tabId=spawned_id))
    value(client.tool("tab_close", tabId=bg_popup))

    # A windowless tab the setting shows in the sidebar may download, and still may after it slept and woke.
    set_shows_work("behind")
    shown_download = value(client.tool("tab_open", url=url + "/index.html?shown-download", windowless=True))["tabId"]
    def shown_download_ends():
        started = value(client.tool("page_download", tabId=shown_download, url=url + "/api/binary"))["downloadId"]
        return eventually(lambda: next((s for s in [value(client.tool("download_status", tabId=shown_download, downloadId=started))["status"]]
                                        if s != "in_progress"), None))
    check("a windowless tab shown in the sidebar downloads", shown_download_ends() == "completed")
    value(client.tool("tab_update", tabId=shown_download, sleep=True))
    check("the shown tab is asleep", not next(t for t in value(client.tool("tabs_list")) if t["id"] == shown_download)["loaded"])
    check("it downloads again after it slept", shown_download_ends() == "completed")
    value(client.tool("tab_close", tabId=shown_download))
    set_shows_work("off")

    before = activations()
    value(client.tool("tab_show", tabId=tab))
    check("tab_show selects the tab", next(t for t in value(client.tool("tabs_list")) if t["id"] == tab).get("selected"))
    activation_check("tab_show never asks to bring Cra forward", lambda b, a: a == b, before)
    value(client.tool("tab_show", tabId=user_tab, activate=True))
    time.sleep(.5)
    activation_check("activate=true does ask to bring Cra forward", lambda b, a: a > b, before)
    value(client.tool("tab_close", tabId=user_tab))
    check("a today tab closes", user_tab not in [t["id"] for t in value(client.tool("tabs_list"))])

    # The pill: Cra's toast names the agent and what it does while it acts; Take Over ends that
    # agent's session only. MCP stays on, so other agents keep working and the stopped one can
    # connect again. The face marks the tabs it worked in; its cursor shows only over a tab the
    # user is looking at, and this Cra is behind other apps.
    bystander = Client()  # only reads, so the pill stays the acting agent's
    value(bystander.tool("tabs_list"))
    log = (folder / "browser.log").read_text(errors="replace")
    check("acting shows the pill with the agent's name and its click", "mcp pill: cra-agent is clicking" in log)
    check("the pill says when the agent types", "mcp pill: cra-agent is typing" in log)
    check("the rows of the tabs it works in show its face", "mcp faces: 1 tab" in log)
    cursor_events = [line for line in log.splitlines() if "mcp cursor:" in line]
    check("no cursor over tabs nobody is looking at", len(cursor_events) == hidden_cursor_baseline,
          cursor_events[hidden_cursor_baseline:])
    # Steps a few milliseconds apart (a script, then a click) don't pile up as overlapping slides:
    # the pill's words change at most once per MCPAgentPresence.pillHold (0.7 s), the latest winning.
    def stamp(line):
        clock = line.split(" ")[1]
        h, m, s = clock.split(":")
        return int(h) * 3600 + int(m) * 60 + float(s)
    # From cra.log, stamped as the words change: browser.log's lines (stderr) get their time when they are written, up
    # to 0.2 s later on a busy Mac.
    shows = [stamp(l) for l in (profile / "cra.log").read_text(errors="replace").splitlines() if "mcp pill shows:" in l]
    # The stamps have no date, so a run over midnight starts again at 0.
    gaps = [round((b - a) % 86400, 3) for a, b in zip(shows, shows[1:])]
    steps = [l for l in log.splitlines() if "mcp pill: " in l]
    check("the pill's words change at most once per 0.7 s", len(shows) >= 2 and all(g >= 0.68 for g in gaps), gaps[:20])
    check("quick steps fold into fewer changes of the pill", len(shows) < len(steps), [len(shows), len(steps)])
    # Discussion #579: in a tab nobody is looking at, the pill is only the agent's face (earlier
    # steps in a shown tab had the whole pill, so a step out of sight shrinks it). The copy may be on screen by now
    # (activate=true above brings it forward), and an agent's tab the user watches keeps the whole pill (#1161), so
    # nobody watches here.
    def set_watched(mode):
        marker = "mcp watched: " + mode
        before = (folder / "browser.log").read_text(errors="replace").count(marker)
        command("cra://debug?mcpWatched=" + mode)
        eventually(lambda: (folder / "browser.log").read_text(errors="replace").count(marker) > before)

    set_watched("never")
    out_of_sight = value(client.tool("tab_open", url=url + "/agent.html?out-of-sight"))["tabId"]
    value(client.tool("page_click", tabId=out_of_sight, selector="#bottom"))
    looks = [l for l in (folder / "browser.log").read_text(errors="replace").splitlines() if "mcp pill look:" in l]
    check("an agent in a tab out of sight shows only its face", looks and looks[-1].endswith("mcp pill look: face"), looks[-3:])
    value(client.tool("tab_close", tabId=out_of_sight))

    # A tab the user watches: the agent's cursor is on it, a target below the fold comes into view
    # by a smooth scroll the user can follow (not a jump), and a wheel scroll is paced under the
    # cursor. This copy is behind other apps, so the shown tab is counted as watched.
    value(client.tool("tab_show", tabId=tab))
    set_watched("on")
    js(tab, "scrollTo(0, 0); window.scrolls = []; addEventListener('scroll', () => window.scrolls.push(Math.round(scrollY))); 1")
    watched_log_start = len((folder / "browser.log").read_text(errors="replace"))
    value(client.tool("page_click", tabId=tab, selector="#bottom"))
    watched_log = (folder / "browser.log").read_text(errors="replace")[watched_log_start:]
    check("a watched click below the fold still clicks", "bottom clicked" in events(tab)[-1:])
    check("the cursor shows over the watched tab", "mcp cursor: shown over the watched tab" in watched_log)
    check("a watched page scrolls to a target out of view, with the cursor on it",
          "mcp cursor: the page scrolls to the target" in watched_log and "mcp cursor: scrolling" in watched_log)
    scrolls = js(tab, "window.scrolls")
    check("the watched scroll is smooth, not one jump", len(set(scrolls)) >= 4, scrolls)
    js(tab, "window.scrolls = []; 1")
    value(client.tool("page_click", tabId=tab, selector="#bottom"))
    check("a target already in view doesn't scroll the page", js(tab, "window.scrolls") == [])
    scrolled = client.tool("page_scroll", tabId=tab, dy=-600)
    value(scrolled)
    check("a watched wheel scroll is paced to follow", scrolled["seconds"] >= 0.25)
    pill_log = lambda: (folder / "browser.log").read_text(errors="replace")
    check("the tab the user looks at gets the whole pill", "mcp pill look: full" in pill_log())
    # A step in a tab out of sight: back to the face; a click on the face opens the whole pill.
    set_watched("never")
    faces = pill_log().count("mcp pill look: face")
    out_of_sight = value(client.tool("tab_open", url=url + "/agent.html?out-of-sight-again"))["tabId"]
    value(client.tool("page_click", tabId=out_of_sight, selector="#bottom"))
    check("a step out of sight shrinks the whole pill to its face", eventually(lambda: pill_log().count("mcp pill look: face") > faces))
    fulls = pill_log().count("mcp pill look: full")
    command("cra://debug?mcpPill=open")
    check("a click on the face opens the whole pill",
          eventually(lambda: "mcp pill: opened from the face" in pill_log() and pill_log().count("mcp pill look: full") > fulls))
    set_watched("off")
    # The ×: the pill stays away while this agent works on, and ⌘. still takes over.
    command("cra://debug?mcpPill=close")
    check("the × puts the pill away", eventually(lambda: "mcp pill: closed until the session ends" in pill_log()))
    looks = pill_log().count("mcp pill look:")
    value(client.tool("page_click", tabId=tab, selector="#bottom"))
    check("the agent keeps working after the ×", "bottom clicked" in events(tab)[-1:])
    time.sleep(.5)
    check("the pill stays away for the rest of the session", pill_log().count("mcp pill look:") == looks)
    command("cra://debug?mcpPill=takeover")
    check("⌘. takes over after the ×", eventually(lambda: "mcp pill: ⌘. took over" in pill_log()))
    check("Take Over ends the acting agent's session", eventually(lambda: client.proc.poll() is not None))
    check("Take Over takes its faces off the sidebar", eventually(lambda: "mcp faces: 0 tabs" in (folder / "browser.log").read_text(errors="replace")))
    check("Take Over leaves MCP on", listening())
    check("another agent keeps working after Take Over", isinstance(value(bystander.tool("tabs_list")), list))
    again = Client()
    check("the stopped agent can connect again", isinstance(value(again.tool("tabs_list")), list))
    again.close(); bystander.close()

    # Issue #1833: an agent that opens a fresh MCP connection for each tool call must keep its face,
    # sidebar card and space face steady across connections for `linger`, without blinking on and off;
    # Take Over still clears them at once.
    c_open = Client()
    ephemeral_tab = value(c_open.tool("tab_open", url=url + "/agent.html?ephemeral"))["tabId"]
    c_open.close()
    command("cra://debug?mcpSidebarMark=spaceFace")
    command("cra://debug?mcpAgentCard=on")
    eventually(lambda: "mcp agent card: on" in (folder / "browser.log").read_text(errors="replace"))
    log_before_ephemeral = len((folder / "browser.log").read_text(errors="replace"))
    c_wait = Client()
    value(c_wait.tool("page_wait", tabId=ephemeral_tab))
    c_wait.close()
    eventually(lambda: "mcp faces: 1 tab" in (folder / "browser.log").read_text(errors="replace")[log_before_ephemeral:])
    c_click = Client()
    value(c_click.tool("page_click", tabId=ephemeral_tab, selector="#bottom"))
    c_click.close()
    for step in (
        lambda c: c.tool("page_screenshot", tabId=ephemeral_tab),
        lambda c: c.tool("page_history", tabId=ephemeral_tab, action="reload"),
        lambda c: c.tool("page_screenshot", tabId=ephemeral_tab),
    ):
        time.sleep(0.25)
        conn = Client()
        res = step(conn)
        assert "result" in res and not res["result"]["isError"], res
        conn.close()
    time.sleep(0.4)
    ephemeral_log = (folder / "browser.log").read_text(errors="replace")[log_before_ephemeral:]
    check("ephemeral per-call connections keep the tab face without blinking off",
          "mcp faces: 1 tab" in ephemeral_log and "mcp faces: 0 tabs" not in ephemeral_log,
          [l for l in ephemeral_log.splitlines() if "mcp faces:" in l])
    command("cra://debug?spaceDock=ephemeral")
    check("ephemeral per-call connections keep the space dock face",
          eventually(lambda: any("space dock ephemeral:" in l and "+agent@" in l
                                 for l in (folder / "browser.log").read_text(errors="replace")[log_before_ephemeral:].splitlines())))
    command("cra://debug?agentCards=ephemeral")
    check("ephemeral per-call connections keep the sidebar card",
          eventually(lambda: "agent cards ephemeral: 'cra-agent is" in (folder / "browser.log").read_text(errors="replace")[log_before_ephemeral:]))
    log_before_takeover = len((folder / "browser.log").read_text(errors="replace"))
    command("cra://debug?mcpPill=takeover")
    check("Take Over clears lingering ephemeral faces immediately",
          eventually(lambda: "mcp faces: 0 tabs" in (folder / "browser.log").read_text(errors="replace")[log_before_takeover:], 3))
    command("cra://debug?agentCards=ephemeral-takeover")
    check("Take Over clears lingering ephemeral cards immediately",
          eventually(lambda: "agent cards ephemeral-takeover: none" in (folder / "browser.log").read_text(errors="replace")[log_before_takeover:], 3))

    # Forget while an ephemeral session is lingering must clear face, pill, and card immediately.
    log_before_forget = len((folder / "browser.log").read_text(errors="replace"))
    c_forget = Client("preapproved-agent")
    value(c_forget.tool("page_click", tabId=ephemeral_tab, selector="#bottom"))
    c_forget.close()
    eventually(lambda: "mcp faces: 1 tab" in (folder / "browser.log").read_text(errors="replace")[log_before_forget:])
    command("cra://debug?mcpForget=preapproved-agent")
    check("Forget clears lingering ephemeral faces immediately",
          eventually(lambda: "mcp faces: 0 tabs" in (folder / "browser.log").read_text(errors="replace")[log_before_forget:], 3))
    command("cra://debug?agentCards=ephemeral-forget")
    check("Forget clears lingering ephemeral cards immediately",
          eventually(lambda: "agent cards ephemeral-forget: none" in (folder / "browser.log").read_text(errors="replace")[log_before_forget:], 3))
    command("cra://debug?mcpPillLook=ephemeral-forget")
    check("Forget clears lingering pill immediately",
          eventually(lambda: "mcp pill look ephemeral-forget: none" in (folder / "browser.log").read_text(errors="replace")[log_before_forget:], 3))
    check("Forget removes the agent from saved approvals", eventually(lambda: saved_agent("preapproved-agent") is None))

    # Natural disconnect of a windowless tab never leaves orphan faces or cards.
    log_before_wl = len((folder / "browser.log").read_text(errors="replace"))
    c_wl = Client()
    wl_tab = value(c_wl.tool("tab_open", url=url + "/agent.html?wl-ephemeral", windowless=True))["tabId"]
    value(c_wl.tool("page_wait", tabId=wl_tab))
    value(c_wl.tool("page_click", tabId=wl_tab, selector="#bottom"))
    c_wl.close()
    check("windowless ephemeral disconnect clears its card, pill, and leaves no orphan tab face",
          eventually(lambda: (
              command("cra://debug?agentCards=wl-ephemeral") is None
              and command("cra://debug?mcpPillLook=wl-ephemeral") is None
              and "agent cards wl-ephemeral: none" in (folder / "browser.log").read_text(errors="replace")[log_before_wl:]
              and "mcp pill look wl-ephemeral: none" in (folder / "browser.log").read_text(errors="replace")[log_before_wl:]
          ), 5)
          and "mcp faces: 1 tab" not in (folder / "browser.log").read_text(errors="replace")[log_before_wl:])

    # Take Over (mcpStop=1) clears only the stopped agent's page_mock rules immediately,
    # even while that agent still has an in-flight call keeping its channel open.
    # Placed after the pill-hold check above because Take Over dismisses the pill immediately.
    mock_ctl = Client()
    takeover_mock_tab = value(mock_ctl.tool("tab_open", url=url + "/mock.html?mock-takeover"))["tabId"]
    value(mock_ctl.tool("page_wait", tabId=takeover_mock_tab, selector="#mock-fetch-live", state="visible"))
    hold_tab = value(mock_ctl.tool("tab_open", url=url + "/mock.html?mock-takeover-hold"))["tabId"]
    value(mock_ctl.tool("page_wait", tabId=hold_tab, selector="#mock-fetch-live", state="visible"))
    client_a = Client()
    client_b = Client()
    value(client_a.tool("page_mock", tabId=takeover_mock_tab, action="set", url="/api/mock-live", body='{"source":"takeover-a"}'))
    value(client_b.tool("page_mock", tabId=takeover_mock_tab, action="set", url="/api/mock/other", body='{"source":"takeover-b"}'))
    def mock_eval(tab_id, expression):
        return value(mock_ctl.tool("page_evaluate", tabId=tab_id, expression=expression))["result"]["value"]
    both_takeover = mock_eval(takeover_mock_tab, "Promise.all([fetch('/api/mock-live').then(r=>r.text()), fetch('/api/mock/other').then(r=>r.text())])")
    check("two clients mock distinct endpoints before Take Over",
          both_takeover == ['{"source":"takeover-a"}', '{"source":"takeover-b"}'],
          both_takeover)
    mock_hold_entered.clear()
    mock_hold_release.clear()
    hold_outcome = {}
    def run_hold():
        try:
            hold_outcome["response"] = client_a.tool("page_evaluate", tabId=hold_tab, expression="fetch('/slow-hold').then(r=>r.text())")
        except Exception as exc:
            hold_outcome["error"] = repr(exc)
    hold_thread = threading.Thread(target=run_hold, daemon=True)
    hold_thread.start()
    try:
        assert mock_hold_entered.wait(timeout=10), "client_a's in-flight /slow-hold request never reached the server"
        stops_before = (folder / "browser.log").read_text(errors="replace").count("mcp: a session stopped from the pill")
        command("cra://debug?mcpStop=1")
        eventually(lambda: (folder / "browser.log").read_text(errors="replace").count("mcp: a session stopped from the pill") > stops_before, timeout=5)
        check("Take Over removes client A's mock while its in-flight call is still held",
              eventually(lambda: (lambda l: l.get("count") == 1 and len(l.get("rules", [])) == 1 and l["rules"][0]["url"].endswith("/api/mock/other"))(
                  value(mock_ctl.tool("page_mock", tabId=takeover_mock_tab, action="list"))), timeout=3))
        assert not mock_hold_release.is_set(), "barrier must still be held when asserting synchronous mock cleanup"
        after_takeover = mock_eval(takeover_mock_tab, "Promise.all([fetch('/api/mock-live').then(r=>r.text()), fetch('/api/mock/other').then(r=>r.text())])")
        check("while client A is still held after Take Over /api/mock-live hits live server while /api/mock/other stays mocked",
              after_takeover == ['{"source":"server","mode":"live"}', '{"source":"takeover-b"}'],
              after_takeover)
    finally:
        mock_hold_release.set()
        hold_thread.join(timeout=10)
        client_a.close()
        client_b.close()
    check("closing client B after Take Over clears remaining rules",
          eventually(lambda: value(mock_ctl.tool("page_mock", tabId=takeover_mock_tab, action="list")).get("count") == 0))
    after_takeover_b = mock_eval(takeover_mock_tab, "Promise.all([fetch('/api/mock-live').then(r=>r.text()), fetch('/api/mock/other').then(r=>r.text())])")
    check("after client B closes both endpoints hit live server",
          after_takeover_b == ['{"source":"server","mode":"live"}', '{"source":"server","other":true}'],
          after_takeover_b)
    value(mock_ctl.tool("tab_close", tabId=hold_tab))
    value(mock_ctl.tool("tab_close", tabId=takeover_mock_tab))
    mock_ctl.close()

    command("cra://debug?mcpApprovesAgents=on")
    command("cra://debug?quit=1")
    check("Cra quits cleanly after saving MCP settings", process.wait(timeout=20) == 0)
    check("pending MCP settings flush before exit", json.loads(mcp_json.read_text()).get("approvesAgents") is True)
    print("ALL " + str(len(checks)) + " CHECKS PASSED", flush=True)
finally:
    if process.poll() is None:
        with commands.open("a") as file:
            file.write("cra://debug?quit=1\n")
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
    for server in servers:
        server.shutdown()
    print("ARTIFACT " + str(folder), flush=True)
