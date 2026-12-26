#!/usr/bin/env python3
"""Real-app MCP regressions with a temporary profile and localhost; briefly opens visible PiP."""
from __future__ import annotations

import argparse
import base64
import json
import os
import plistlib
import re
import select
import socket
import struct
import subprocess
import tempfile
import threading
import time
import typing
import uuid
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/CraDev.app")
parser.add_argument("--pause-before-input", action="store_true", help="Wait for a start-input file after focusing the test window.")
parser.add_argument("--hold", action="store_true", help="Keep the isolated instance for a real MCP client; Ctrl-C cleans up.")
parser.add_argument("--with-pip", action="store_true", help="Also check Document PiP, which floats a window over the screen.")
options = parser.parse_args()
app = Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as bundle_info:
    executable = app / "Contents/MacOS" / plistlib.load(bundle_info)["CFBundleExecutable"]
folder = Path(tempfile.mkdtemp(prefix="cra-mcp-integration-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
commands = folder / "commands"
commands.touch()
socket_path = profile / "mcp.sock"
log = (folder / "browser.log").open("ab")
process = None
clients: list[Client] = []
checks: list[str] = []
seen_paths: set[str] = set()
PollResult = typing.TypeVar("PollResult")

def check(name, condition, detail=None):
    assert condition, name if detail is None else f"{name}: {detail}"
    checks.append(name)
    print(f"PASS {name}", flush=True)

def eventually(predicate: typing.Callable[[], PollResult | None], timeout: float = 15) -> PollResult:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if observed := predicate():
            return observed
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
            width, height, bit_depth, color_type, _, _, interlace = struct.unpack(">2I5B", chunk)
            assert bit_depth == 8 and color_type in (2, 6) and interlace == 0, (bit_depth, color_type, interlace)
        elif kind == b"IDAT":
            idat.extend(chunk)
        elif kind == b"IEND":
            break
    assert width and height, "missing IHDR"
    raw = zlib.decompress(bytes(idat))
    bpp = 3 if color_type == 2 else 4
    stride = width * bpp
    rows: list[bytes] = []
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
            raise AssertionError(f"unsupported PNG filter {flt}")
        rows.append(bytes(line))
    def pixel(x, y):
        row = rows[y]
        start = x * bpp
        return row[start], row[start + 1], row[start + 2]

    return width, height, pixel

uploaded: dict[str, bytes] = {}
download_cookies: list[str] = []
delayed_requests = 0
class Fixture(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        seen_paths.add(self.path)
        global delayed_requests
        delayed_body = None
        if self.path == '/download/no-headers':
            time.sleep(70)
            return
        if self.path.startswith('/download/delayed'):
            delayed_requests += 1
            delayed_body = str(delayed_requests).encode()
            time.sleep(.4)
        if self.path.startswith('/download/'):
            download_cookies.append(self.headers.get('Cookie', ''))
            if self.path == '/download/redirect':
                self.send_response(302); self.send_header('Location', '/download/auth.txt'); self.end_headers(); return
            if 'mcp_fixture=session' not in self.headers.get('Cookie', ''):
                self.send_response(403); self.end_headers(); return
            self.send_response(200)
            self.send_header('Content-Type', 'application/octet-stream')
            self.send_header('Content-Disposition', 'attachment; filename="../../escape.txt"')
            self.send_header('Content-Length', '67108865' if self.path.endswith('/oversize') else '1048576' if self.path.endswith('/slow') else str(len(delayed_body)) if delayed_body else '25')
            self.end_headers()
            try:
                if self.path.endswith('/slow'):
                    for _ in range(1024): self.wfile.write(b'x'*1024); self.wfile.flush(); time.sleep(.03)
                elif self.path.endswith('/oversize'): self.wfile.write(b'x')
                else: self.wfile.write(delayed_body or b'Cra authenticated sample\n')
            except (BrokenPipeError, ConnectionResetError): pass
            return
        page = {'/comment-upload': 'comment-upload.html', '/clearing-upload': 'clearing-upload.html', '/shadow-upload': 'shadow-upload.html', '/closed-shadow': 'closed-shadow.html', '/upload-frame': 'upload-frame.html', '/upload-components.js': 'upload-components.js', '/drag-target-ref': 'drag-target-ref.html', '/drag-target-frame': 'drag-target-frame.html'}.get(self.path.split('?', 1)[0], 'transfers.html')
        self.send_response(200)
        self.send_header('Content-Type', 'text/javascript' if page.endswith('.js') else 'text/html; charset=utf-8')
        if self.path == '/normal': self.send_header('Set-Cookie', 'mcp_fixture=session; Path=/; HttpOnly; SameSite=Strict')
        self.end_headers()
        try: self.wfile.write((Path(__file__).parent / 'Fixtures/MCP' / page).read_bytes())
        except (BrokenPipeError, ConnectionResetError): pass
    def do_POST(self) -> None:
        body = self.rfile.read(int(self.headers.get('Content-Length', '0')))
        uploaded[self.path] = body
        self.send_response(200); self.end_headers(); self.wfile.write(b'Received '+str(len(body)).encode()+b' bytes')
    def log_message(self, *args: object, **kwargs: object) -> None: pass

http = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=http.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{http.server_port}"

def command(action: str) -> None:
    with commands.open("a") as file:
        file.write(f"{action}\n")

def launch(enabled):
    global process
    # No spare pages: the suite counts the engine's live pages, and a spare made ahead for the next tab
    # (SparePages, 1 s after a tab opens) lands between a baseline and the windowless page it measures.
    environment = dict(os.environ, CRA_DATA_DIR=str(profile), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1",
                       CRA_SPARE_PAGES="0")
    media_args = ["--use-fake-device-for-media-stream"] if options.with_pip else []
    process = subprocess.Popen([str(executable), *media_args, "-mcpEnabled", "YES" if enabled else "NO", "-mcpApprovesAgents", "YES", "-mcpAllowsScripts", "YES"],
                               env=environment, stdout=log, stderr=log)
    marker = f"pid {process.pid} reads commands from CRA_COMMAND_FILE".encode()
    eventually(lambda: marker in (folder / "browser.log").read_bytes())
    if enabled:
        def listening() -> bool:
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
        except subprocess.TimeoutExpired as e:
            process.kill()
            process.wait()
            raise AssertionError("Browser did not quit cleanly") from e

class Client:
    def __init__(self):
        self.proc = subprocess.Popen([str(executable), "--mcp", str(socket_path)],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        assert self.proc.stdin is not None and self.proc.stdout is not None
        self.stdin = self.proc.stdin
        self.stdout = self.proc.stdout
        self.next_id = 0
        clients.append(self)
        handshake = self.call("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                             "clientInfo": {"name": "cra-integration", "version": "1"}})
        assert "result" in handshake, handshake
        self.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.stdin.flush()
    def call(self, method, params=None):
        self.next_id += 1
        request = {"jsonrpc": "2.0", "id": self.next_id, "method": method}
        if params is not None:
            request["params"] = params
        self.stdin.write(json.dumps(request).encode() + b"\n")
        self.stdin.flush()
        assert select.select([self.stdout], [], [], 125)[0], "MCP response timeout"
        line = self.stdout.readline()
        if not line:
            raise EOFError("MCP connection closed")
        reply = json.loads(line)
        assert reply["id"] == self.next_id
        return reply
    def tool(self, name, arguments=None):
        return self.call("tools/call", {"name": name, "arguments": arguments or {}})
    def close(self):
        if self.proc.poll() is None:
            self.stdin.close()
            self.proc.wait(timeout=5)

def value(reply):
    assert not reply.get("error"), reply
    payload = reply["result"]
    assert not payload.get("isError"), payload
    return json.loads(payload["content"][0]["text"])

def tabs(session: Client):
    return value(session.tool("tabs_list"))

def evaluate(session: Client, tab, expression):
    return session.tool("page_evaluate", {"tabId": tab, "expression": expression})

def js(session: Client, tab, expression):
    return value(evaluate(session, tab, expression))["result"].get("value")

def fail(name, reply):
    check(name, bool(reply.get('error') or reply.get('result',{}).get('isError')))

def ready(session: Client, tab):
    eventually(lambda: next((t for t in tabs(session) if t['id']==tab and t['loaded']), None))
    value(session.tool('page_wait', {'tabId':tab}))

def terminal(session: Client, tab, identifier):
    def terminal_state():
        state=value(session.tool('download_status',{'tabId':tab,'downloadId':identifier}))
        return state if state['status']!='in_progress' else None
    return eventually(terminal_state)

def debug_count(query: str, pattern: str) -> int:
    with (folder / "browser.log").open(errors="replace") as browser_log:
        offset = browser_log.seek(0, os.SEEK_END)
        command(f"cra://debug?{query}")

        def find_count() -> re.Match[str] | None:
            browser_log.seek(offset)
            return re.search(pattern, browser_log.read())

        entry = eventually(find_count)
    return int(entry[1])

def live_count() -> int:
    return debug_count("windows=1", r"Cra windows: liveBrowsers=(\d+)")

def doc_pip_count() -> int:
    return debug_count("docPip=mcp", r"Cra docPip mcp: windows=(\d+)")

def auto_pip_after_snapshot(session: Client, *, inspected: bool) -> None:
    # Chromium allows automatic PiP on file and HTTPS pages. Inspect the same tab
    # on loopback before it joins the local file call, with the MCP client still connected.
    fixture = (Path(__file__).parent / "Fixtures/MCP/auto-pip-call.html").resolve().as_uri()
    browser_log = profile / "cra.log"
    address = f"{url}/before-call?inspected={inspected}"
    command(f"cra://open?url={quote(address, safe='')}")
    tab = eventually(lambda: next((t["id"] for t in tabs(session) if t["url"] == address and t["loaded"]), None))
    if inspected:
        value(session.tool("page_snapshot", {"tabId": tab}))
    offset = browser_log.stat().st_size

    def since(pattern: str) -> re.Match[str] | None:
        with browser_log.open() as log_file:
            log_file.seek(offset)
            entries = log_file.read()
        return re.search(pattern, entries)

    command("cra://debug?cdp=Page.navigate&params=" + quote(json.dumps({"url": fixture}), safe=""))
    eventually(lambda: since("wants to use your microphone"))
    command("cra://debug?permissionCard=Allow")
    eventually(lambda: since("uses the camera or microphone"))
    away = f"{url}/away"
    command(f"cra://open?url={quote(away, safe='')}")
    pip_entry = eventually(lambda: since(r"its Picture in Picture a second on: ([^\n]+)"))
    check("automatic call PiP after page_snapshot" if inspected else "automatic call PiP without inspection",
          "windows=1" in pip_entry[1] and "onScreen=1" in pip_entry[1], pip_entry[1])
    away_tab = eventually(lambda: next((t["id"] for t in tabs(session) if t["url"] == away and t.get("active")), None))
    value(session.tool("tab_show", {"tabId": tab}))
    eventually(lambda: since("comes back from its Picture in Picture"))
    value(session.tool("tab_close", {"tabId": tab}))
    value(session.tool("tab_close", {"tabId": away_tab}))

def settled(session: Client, tab, identifier):
    return eventually(lambda: value(session.tool('download_status',{'tabId':tab,'downloadId':identifier})).get('canStartNext'))

try:
    root=profile/'mcp-transfers';root.mkdir(mode=0o700)
    orphan=root/('upload-'+str(uuid.uuid4()));orphan.mkdir(mode=0o700);(orphan/'synthetic.txt').write_text('discard')
    retained=root/('download-'+str(uuid.uuid4()));retained.mkdir(mode=0o700);(retained/'download').write_text('keep')
    preferences=profile/'Chromium/Default/Preferences'
    preferences.parent.mkdir(parents=True,exist_ok=True)
    permission_history={'Notifications':{'ignore_count':2},'Geolocation':{'dismiss_count':1}}
    preferences.write_text(json.dumps({'profile':{'content_settings':{'exceptions':{'permission_autoblocking_data':{url+',*':{'setting':permission_history}}}}}}))
    launch(True)
    check('restart removes orphan uploads but keeps completed exports',not orphan.exists() and (retained/'download').read_text()=='keep')
    client=Client()
    command('cra://open?url='+quote(url+'/normal',safe=''))
    normal=eventually(lambda: next((t['id'] for t in tabs(client) if t['url']==url+'/normal'),None))
    ready(client,normal)
    baseline=live_count()
    check('40 tools advertised (history off)',len(client.call('tools/list')['result']['tools'])==40)
    agent=value(client.tool('tab_open',{'url':url+'/agent','windowless':True}))['tabId']
    ready(client,agent)
    eventually(lambda:live_count()==baseline+1)
    check('agent tab has visible rendering without a window', js(client,agent,'document.visibilityState')=='visible')
    check('windowless viewport is 1280x800',js(client,agent,'[innerWidth,innerHeight]')==[1280,800])
    result=value(client.tool('page_fill',{'tabId':agent,'selector':'#name','text':'Unsichtbar 👋 Ä'}))
    check('windowless Unicode input is trusted', result['trustedEvents']['keydown']==result['trustedEvents']['keyup'] and js(client,agent,'document.querySelector("#name").value')=='Unsichtbar 👋 Ä')
    check('background input does not alter foreground page',js(client,normal,'document.querySelector("#name").value')=='')
    screenshot=client.tool('page_screenshot',{'tabId':agent})
    check('windowless screenshot',screenshot['result']['content'][0]['type']=='image')
    (folder/'agent.jpg').write_bytes(base64.b64decode(screenshot['result']['content'][0]['data']))
    second=Client()
    check('agent tabs are connection-private',agent not in [t['id'] for t in tabs(second)])
    fail('other client cannot read agent tab',second.tool('page_read',{'tabId':agent}))
    fail('background tab cannot unexpectedly appear',client.tool('tab_show',{'tabId':agent}))
    result=value(client.tool('page_drag',{'tabId':agent,'selector':'#drag-source','targetSelector':'#drop-target'}))
    check('HTML drag delivered trusted drop and payload',result['kind']=='html' and result['trustedEvents']['drop']>0 and js(client,agent,'document.querySelector("#drag-result").textContent')=='cra-native-card')
    result=value(client.tool('page_drag',{'tabId':agent,'selector':'#pointer-source','targetSelector':'#pointer-target'}))
    check('pointer drag with native pointer capture',result['kind']=='pointer' and js(client,agent,'document.querySelector("#pointer-result").textContent').startswith('Released '))
    # A path drag strokes through screenshot points (here CSS pixels: the windowless viewport is 1280 wide).
    check('screenshot before a path drag',client.tool('page_screenshot',{'tabId':agent})['result']['content'][0]['type']=='image')
    ends=js(client,agent,'["#pointer-source","#pointer-target"].map(s=>(r=>[r.x+r.width/2,r.y+r.height/2])(document.querySelector(s).getBoundingClientRect()))')
    before=len(js(client,agent,'transferEvents'))
    stroke=[{'x':ends[0][0]+(ends[1][0]-ends[0][0])*i/8,'y':ends[0][1]} for i in range(9)]
    result=value(client.tool('page_drag',{'tabId':agent,'path':stroke}))
    moves=[e for e in js(client,agent,'transferEvents')[before:] if e['type']=='pointermove' and e['target']=='pointer-source']
    released=js(client,agent,'document.querySelector("#pointer-result").textContent')
    # The press counts as pointerdown too, not only mousedown (#1251).
    check('path drag counts its press as pointerdown',result['trustedEvents'].get('pointerdown')==1 and result['trustedEvents'].get('mousedown')==1)
    check('path drag strokes through every point and releases at the last',result['kind']=='path' and result['points']==9 and len(moves)>=8
          and all(e['trusted'] for e in moves) and released=='Released '+str(round(ends[1][0]-ends[0][0]))+'px')
    box=js(client,agent,'(r=>[r.x+r.width/2,r.y+r.height/2])(document.querySelector("#drag-source").getBoundingClientRect())')
    drops=len([e for e in js(client,agent,'transferEvents') if e['type']=='drop'])
    fail('path drag on an HTML draggable is refused, not left mid-drag',client.tool('page_drag',{'tabId':agent,'path':[{'x':box[0],'y':box[1]},{'x':box[0]+60,'y':box[1]},{'x':box[0]+120,'y':box[1]}]}))
    # A two-point path's only move can start the HTML drag, its notification arriving after the move.
    fail('two-point path drag on an HTML draggable is refused',client.tool('page_drag',{'tabId':agent,'path':[{'x':box[0],'y':box[1]},{'x':box[0]+120,'y':box[1]}]}))
    check('refused path drag dropped nothing',len([e for e in js(client,agent,'transferEvents') if e['type']=='drop'])==drops)
    fail('path point outside the viewport refused',client.tool('page_drag',{'tabId':agent,'path':[{'x':10,'y':10},{'x':10,'y':5000}]}))
    fail('path with a selector refused',client.tool('page_drag',{'tabId':agent,'selector':'#pointer-source','path':stroke}))
    fail('ambiguous drag source refused',client.tool('page_drag',{'tabId':agent,'selector':'.card','targetSelector':'#drop-target'}))
    fail('absent drop target refused',client.tool('page_drag',{'tabId':agent,'selector':'#drag-source','targetSelector':'#absent'}))
    drag_tab=value(client.tool('tab_open',{'url':url+'/drag-target-ref','windowless':True}))['tabId'];ready(client,drag_tab)
    eventually(lambda:js(client,drag_tab,'document.querySelector("#drag-frame").contentDocument?.querySelector("#frame-drop") ? 1 : 0')==1)
    drag_elements=value(client.tool('page_snapshot',{'tabId':drag_tab}))['elements']
    def drag_refs(name,frame=None):
        return [r['ref'] for r in drag_elements if r.get('name')==name and r.get('ref') and r.get('frame')==frame]
    card_ref=drag_refs('Drag card')[0]
    zone_refs=drag_refs('Drop zone')
    ptr_ref=drag_refs('Pointer card')[0]
    lane_refs=drag_refs('Pointer lane')
    frame_zone_ref=drag_refs('Frame drop zone',1)[0]
    check('snapshot assigns distinct refs to identically named drop zones',len(zone_refs)==2 and zone_refs[0]!=zone_refs[1] and len(lane_refs)==2 and lane_refs[0]!=lane_refs[1])
    result=value(client.tool('page_drag',{'tabId':drag_tab,'ref':card_ref,'targetRef':zone_refs[1]}))
    check('HTML drag with targetRef hits only the second identically named target',
          result['kind']=='html' and result['trustedEvents']['drop']>0 and js(client,drag_tab,'dragStats.htmlDrops')=={'first':0,'second':1})
    result=value(client.tool('page_drag',{'tabId':drag_tab,'selector':'#drag-card','targetRef':zone_refs[0]}))
    check('HTML drag with selector and targetRef hits only the first target',
          result['kind']=='html' and result['trustedEvents']['drop']>0 and js(client,drag_tab,'dragStats.htmlDrops')=={'first':1,'second':1})
    result=value(client.tool('page_drag',{'tabId':drag_tab,'ref':ptr_ref,'targetRef':lane_refs[1]}))
    check('pointer drag with targetRef hits only the second identically named lane',
          result['kind']=='pointer' and js(client,drag_tab,'dragStats.pointerUps')=={'first':0,'second':1})
    def assert_no_pointer_input(label,reply,expected_code=None):
        is_err=bool(reply.get('error') or reply.get('result',{}).get('isError'))
        stats=js(client,drag_tab,'dragStats')
        inp=reply.get('result',{}).get('structuredContent',{}).get('input',{})
        code_ok=expected_code is None or inp.get('code')==expected_code
        state_ok=bool(reply.get('error')) or (inp.get('status')=='not_dispatched' and inp.get('dispatchAttempted') is False and code_ok)
        check(label,is_err and state_ok and stats['pointerdown']==0 and stats['pointermove']==0,(reply,stats))
    js(client,drag_tab,'resetDragStats(); document.querySelector("#cover").hidden=false;')
    assert_no_pointer_input('occluded targetRef rejected before pointer events',
                            client.tool('page_drag',{'tabId':drag_tab,'ref':card_ref,'targetRef':zone_refs[1]}),'input_failed')
    js(client,drag_tab,'document.querySelector("#cover").hidden=true; resetDragStats();')
    drag_other=value(client.tool('tab_open',{'url':url+'/drag-target-ref','windowless':True}))['tabId'];ready(client,drag_other)
    other_elements=value(client.tool('page_snapshot',{'tabId':drag_other}))['elements']
    other_zone_ref=[r['ref'] for r in other_elements if r.get('name')=='Drop zone' and r.get('ref')][0]
    js(client,drag_tab,'resetDragStats();')
    assert_no_pointer_input('cross-tab targetRef rejected before pointer events',
                            client.tool('page_drag',{'tabId':drag_tab,'ref':card_ref,'targetRef':other_zone_ref}),'reference_unavailable')
    value(client.tool('tab_close',{'tabId':drag_other}))
    js(client,drag_tab,'''(() => {
      resetDragStats();
      const r=document.querySelector('#drag-frame').contentDocument.querySelector('#frame-drop').getBoundingClientRect();
      const s=document.createElement('div'); s.id='frame-drag-sentinel'; s.textContent='untouched';
      Object.assign(s.style,{position:'fixed',left:r.x+'px',top:r.y+'px',width:r.width+'px',height:r.height+'px',zIndex:9999});
      s.addEventListener('pointerdown',()=>{s.textContent='hit'}); s.addEventListener('drop',()=>{s.textContent='hit'});
      document.body.append(s);
    })()''')
    assert_no_pointer_input('iframe targetRef rejected before pointer events',
                            client.tool('page_drag',{'tabId':drag_tab,'ref':card_ref,'targetRef':frame_zone_ref}),'input_failed')
    check('refused iframe targetRef did not touch top-page sentinel',js(client,drag_tab,'document.querySelector("#frame-drag-sentinel").textContent')=='untouched')
    js(client,drag_tab,'document.querySelector("#frame-drag-sentinel").remove(); resetDragStats();')
    assert_no_pointer_input('iframe source ref rejected before pointer events',
                            client.tool('page_drag',{'tabId':drag_tab,'ref':frame_zone_ref,'targetRef':zone_refs[0]}),'input_failed')
    js(client,drag_tab,'document.querySelectorAll(".drop-slot")[1].remove(); resetDragStats();')
    assert_no_pointer_input('stale detached targetRef rejected before pointer events',
                            client.tool('page_drag',{'tabId':drag_tab,'ref':card_ref,'targetRef':zone_refs[1]}),'input_failed')
    value(client.tool('page_navigate',{'tabId':drag_tab,'url':url+'/drag-target-ref?v=2'}));ready(client,drag_tab)
    assert_no_pointer_input('changed-document targetRef rejected before pointer events',
                            client.tool('page_drag',{'tabId':drag_tab,'selector':'#drag-card','targetRef':zone_refs[0]}),'reference_unavailable')
    v2_elements=value(client.tool('page_snapshot',{'tabId':drag_tab}))['elements']
    v2_card=[r['ref'] for r in v2_elements if r.get('name')=='Drag card' and r.get('ref')][0]
    v2_zones=[r['ref'] for r in v2_elements if r.get('name')=='Drop zone' and r.get('ref')]
    batch_reply=client.tool('page_batch',{'tabId':drag_tab,'steps':[{'tool':'page_drag','arguments':{'ref':v2_card,'targetRef':v2_zones[1]}}]})
    check('page_batch runs page_drag with targetRef',
          not batch_reply.get('error') and not batch_reply['result'].get('isError')
          and batch_reply['result']['structuredContent']['steps'][0]['status']=='succeeded'
          and js(client,drag_tab,'dragStats.htmlDrops')=={'first':0,'second':1},batch_reply)
    value(client.tool('tab_close',{'tabId':drag_tab}))
    files=[folder/'sample.txt',folder/'other.txt']
    files[0].write_bytes(b'Native upload: '+bytes(range(32)))
    files[1].write_bytes('Grüsse 👋'.encode())
    for _ in range(17):
        response=client.tool('page_upload',{'tabId':agent,'selector':'#name','paths':[str(files[0])]})
        assert response['result'].get('isError')
    check('invalid targets do not consume upload quota',not list((profile/'mcp-transfers').glob('upload-*')))
    for _ in range(17):
        rejected=value(client.tool('tab_open',{'url':url+'/rejected'}))['tabId'];ready(client,rejected)
        assert client.tool('page_upload',{'tabId':rejected,'selector':'#name','paths':[str(files[0])]} )['result'].get('isError')
        # Leave the tab open: cleanup must follow validation, not rely on closing a tab.
    value(client.tool('tab_show',{'tabId':normal}))
    for _ in range(17):
        assert client.tool('download_status',{'tabId':normal,'downloadId':'invalid'})['result'].get('isError')
    result=value(client.tool('page_upload',{'tabId':agent,'selector':'#upload','paths':[str(f) for f in files]}))
    check('rejected uploads across 17 normal tabs leave transfer capacity available',len(result['files'])==2)
    check('multiple native file selection',len(result['files'])==2 and result['trustedEvents']['change']>0)
    value(client.tool('page_click',{'tabId':agent,'selector':'#send-files'}))
    eventually(lambda:len(uploaded)==2)
    check('uploaded bytes reach HTTP server exactly',uploaded['/upload/sample.txt']==files[0].read_bytes() and uploaded['/upload/other.txt']==files[1].read_bytes())
    # Wait for actual off-main staging, then cancel before Chromium selection.
    # A clone is instant, so the copies are written out here, as for a file on another disk (#2660).
    # Commands run in order, so an answer to the next one says this one took effect: a first upload that is still
    # cloned would be in the page before its cancellation, and Cra keeps the files a page holds.
    command('cra://debug?mcpUploadsWrite=1');live_count()
    large=folder/'staging-cancel.bin'
    with large.open('wb') as output_file: output_file.truncate(512*1024*1024)
    most_staged=0
    for attempt in range(17):
        staged_before=set((profile/'mcp-transfers').glob('upload-*'))
        client.next_id+=1;request_id=client.next_id
        upload_request={'jsonrpc':'2.0','id':request_id,'method':'tools/call','params':{'name':'page_upload','arguments':{'tabId':agent,'selector':'#upload','paths':[str(large)]*4}}}
        client.stdin.write(json.dumps(upload_request).encode()+b'\n');client.stdin.flush()
        staging_deadline=time.monotonic()+5
        while not (set((profile/'mcp-transfers').glob('upload-*'))-staged_before):
            assert time.monotonic()<staging_deadline,'staging did not start'
            assert not select.select([client.stdout],[],[],0)[0],'upload finished before staging cancellation'
            time.sleep(.001)
        client.stdin.write(json.dumps({'jsonrpc':'2.0','method':'notifications/cancelled','params':{'requestId':request_id}}).encode()+b'\n');client.stdin.flush()
        assert select.select([client.stdout],[],[],15)[0]
        response=json.loads(client.stdout.readline())
        assert response['id']==request_id and response['result'].get('isError'),response
        def staging_restored(expected: set[Path] = staged_before) -> bool:
            global most_staged
            staged=set((profile/'mcp-transfers').glob('upload-*'))
            written=0
            for copy in (f for folder_ in staged-expected for f in folder_.rglob('*.bin')):
                try: written+=copy.stat().st_size
                except FileNotFoundError: pass
            most_staged=max(most_staged,written)
            return staged == expected
        try: eventually(staging_restored)
        except AssertionError:
            left=set((profile/'mcp-transfers').glob('upload-*'))
            raise AssertionError(f'cancelled upload {attempt+1}: left {[str(f.relative_to(profile)) for d in left-staged_before for f in d.rglob("*")]}, lost {len(staged_before-left)}, answer {response["result"]}') from None
    check('17 cancellations during real staging release files and quota',True)
    # The copy itself stops: it doesn't write all 2 GiB nobody waits for (#2660).
    check('a cancelled upload stops copying',most_staged<1024*1024*1024)
    command('cra://debug?mcpUploadsWrite=0');live_count()
    # A file far over the old 16 MiB reaches the page whole: its size, and its last bytes as the page reads them (#2660).
    video=folder/'video.mov'
    with video.open('wb') as output_file:
        output_file.seek(2*1024*1024*1024-4);output_file.write(b'last')
    result=value(client.tool('page_upload',{'tabId':agent,'selector':'#upload','paths':[str(video)]}))
    check('2 GiB upload accepted',len(result['files'])==1 and result['files'][0].get('size')==2*1024*1024*1024)
    check('page reads the end of a 2 GiB upload',js(client,agent,'(async()=>{const f=document.querySelector("#upload").files[0];return await f.slice(f.size-4).text()})()')=='last')
    value(client.tool('page_upload',{'tabId':agent,'selector':'#hidden-upload','paths':[str(files[0])]}))
    check('hidden file input uses native selection',js(client,agent,'document.querySelector("#hidden-upload").files[0].name')=='sample.txt')
    fail('single input refuses multiple files',client.tool('page_upload',{'tabId':agent,'selector':'#hidden-upload','paths':[str(f) for f in files]}))
    fail('disabled file input refused',client.tool('page_upload',{'tabId':agent,'selector':'#disabled-upload','paths':[str(files[0])]}))
    # Uploaders inside open shadow roots, as reddit.com's community and profile image uploaders are
    # (12 Nov 2026): the input is hidden and has no ref, so page_upload takes the uploader's button,
    # label, host or slotted control, and still selects through Chromium with a trusted change event.
    shadow=value(client.tool('tab_open',{'url':url+'/shadow-upload','windowless':True}))['tabId'];ready(client,shadow)
    eventually(lambda:js(client,shadow,'document.querySelector("#frame").contentDocument?.querySelector("settings-dropzone")?.shadowRoot ? 1 : 0')==1)
    shadow_elements=value(client.tool('page_snapshot',{'tabId':shadow}))['elements']
    def shadow_ref(name,frame=None):
        found=[r['ref'] for r in shadow_elements if r.get('name')==name and r.get('ref') and r.get('frame')==frame]
        assert len(found)==1,(name,[r for r in shadow_elements if r.get('name')==name])
        return found[0]
    def shown(selector,frame=False):
        return js(client,shadow,('document.querySelector("#frame").contentDocument' if frame else 'document')+'.querySelector("'+selector+'").textContent')
    result=value(client.tool('page_upload',{'tabId':shadow,'ref':shadow_ref('Drag and drop or browse your device'),'paths':[str(files[0])]}))
    check('shadow-root dropzone button selects its hidden input natively',shown('#avatar-result')=='trusted sample.txt' and result['trustedEvents']['change']>0)
    value(client.tool('page_upload',{'tabId':shadow,'selector':'avatar-upload','paths':[str(files[1])]}))
    check('component host selector reaches the input in its shadow roots',shown('#avatar-result')=='trusted other.txt')
    # A label has no ref of its own (only its text row): point at it in a screenshot instead.
    shot=json.loads(client.tool('page_screenshot',{'tabId':shadow})['result']['content'][1]['text'])
    box=js(client,shadow,'(r=>[r.x+r.width/2,r.y+r.height/2])(document.querySelector("#banner").shadowRoot.querySelector("label").getBoundingClientRect())')
    check('screenshot pixels are CSS pixels here','(CSS pixels)' in shot['coordinates']
          and [shot['width'],shot['height']]==js(client,shadow,'[document.documentElement.clientWidth,document.documentElement.clientHeight]'))
    value(client.tool('page_upload',{'tabId':shadow,'x':box[0],'y':box[1],'paths':[str(files[0])]}))
    check('label in a shadow root, by x/y, selects its own control of two',shown('#banner-result')=='trusted sample.txt'
          and js(client,shadow,'document.querySelector("#banner").shadowRoot.querySelector("#banner-extra").files.length')==0)
    value(client.tool('page_upload',{'tabId':shadow,'selector':'#slotted-button','paths':[str(files[0])]}))
    check('button slotted into a component selects the component input',shown('#slotted-result')=='trusted sample.txt')
    value(client.tool('page_upload',{'tabId':shadow,'selector':'#light-label','paths':[str(files[1])]}))
    check('label selects its file input',shown('#light-result')=='trusted other.txt')
    value(client.tool('page_upload',{'tabId':shadow,'ref':shadow_ref('Drag and drop or browse your device',1),'paths':[str(files[1])]}))
    check('dropzone in a same-site iframe selects natively',shown('#frame-result',True)=='trusted other.txt')
    # Put a top-page sentinel at the frame-local point a mistaken chooser click would use.
    js(client,shadow,'''(() => {
      const r=document.querySelector('#frame').contentDocument.querySelector('#frame-late-button').getBoundingClientRect();
      const sentinel=document.createElement('button'); sentinel.id='frame-click-sentinel'; sentinel.textContent='No click';
      Object.assign(sentinel.style,{position:'fixed',left:r.x+'px',top:r.y+'px',width:r.width+'px',height:r.height+'px',zIndex:9999});
      sentinel.onclick=()=>sentinel.textContent='clicked'; document.body.append(sentinel);
    })()''')
    fail('button-only uploader in a frame refused',client.tool('page_upload',{'tabId':shadow,'ref':shadow_ref('Browse late frame files',1),'paths':[str(files[0])]}))
    check('refused frame chooser did not click the top page',shown('#frame-click-sentinel')=='No click')
    js(client,shadow,'document.querySelector("#frame-click-sentinel").remove()')
    fail('two inputs behind one button refused',client.tool('page_upload',{'tabId':shadow,'ref':shadow_ref('Browse either'),'paths':[str(files[0])]}))
    fail('text field near no uploader refused',client.tool('page_upload',{'tabId':shadow,'selector':'#note','paths':[str(files[0])]}))
    fail('plain text refused',client.tool('page_upload',{'tabId':shadow,'selector':'#plain-text','paths':[str(files[0])]}))
    # Invalid paths on a chooser-opening button must fail during staging before any click or chooser interception.
    js(client,shadow,'window.__lateButtonClicks=0;document.querySelector("#late-button").addEventListener("click",()=>{window.__lateButtonClicks++},true);')
    late_symlink=folder/'late-symlink.txt'
    late_symlink.symlink_to(files[0])
    for label,bad_path in [('nonexistent',folder/'does-not-exist.txt'),('symlink',late_symlink)]:
        bad_reply=client.tool('page_upload',{'tabId':shadow,'selector':'#late-button','paths':[str(bad_path)]})
        fail(f'chooser upload with {label} path refused',bad_reply)
        bad_input=bad_reply.get('result',{}).get('structuredContent',{}).get('input',{})
        check(f'chooser upload with {label} path did not click or dispatch',
              js(client,shadow,'window.__lateButtonClicks')==0
              and shown('#late-result')=='No file'
              and bad_input.get('status')=='not_dispatched'
              and bad_input.get('dispatchAttempted') is False,
              detail=bad_reply)
    # A button that makes its input only on click (github.com's comment uploader): its chooser gets the files.
    result=value(client.tool('page_upload',{'tabId':shadow,'selector':'#late-button','paths':[str(f) for f in files]}))
    check('button that opens a file chooser on click gets the files',shown('#late-result')=='trusted sample.txt,other.txt'
          and result['fileInput']=='The file chooser this button opened.' and result['status']=='completed'
          and [f['name'] for f in result['files']]==['sample.txt','other.txt'] and result['trustedEvents']['change']>0)
    fail('link that would open a chooser refused',client.tool('page_upload',{'tabId':shadow,'selector':'#late-link','paths':[str(files[0])]}))
    check('refused link received no click',shown('#late-link-result')=='No click')
    fail('chooser whose change never reaches Cra reports failure',client.tool('page_upload',{'tabId':shadow,'selector':'#silent-late-button','paths':[str(files[0])]}))
    fail('form submit button refused',client.tool('page_upload',{'tabId':shadow,'selector':'#form-submit','paths':[str(files[0])]}))
    check('refused form button did not submit',shown('#form-result')=='No submit')
    submit_box=js(client,shadow,'(r=>[r.x+r.width/2,r.y+r.height/2])(document.querySelector("#shadow-submit").shadowRoot.querySelector("button").getBoundingClientRect())')
    fail('shadow component submit button by x/y refused',client.tool('page_upload',{'tabId':shadow,'x':submit_box[0],'y':submit_box[1],'paths':[str(files[0])]}))
    check('refused shadow form button did not submit',shown('#form-result')=='No submit')
    fail('button that opens no file chooser refused',client.tool('page_upload',{'tabId':shadow,'selector':'#idle-button','paths':[str(files[0])]}))
    # A button whose click opens alert(): the call says so, and its cleanup still ends interception (#1058 review).
    asked=value(client.tool('page_upload',{'tabId':shadow,'selector':'#alert-late-button','paths':[str(files[0])]}))
    check('button that opens a dialog instead of a chooser reports it',asked.get('status')=='dialog_opened')
    value(client.tool('page_dialog',{'tabId':shadow,'action':'accept'}))
    again=value(client.tool('page_upload',{'tabId':shadow,'selector':'#late-button','paths':[str(files[1])]}))
    check('chooser upload works after the dialog',again['status']=='completed' and eventually(lambda:shown('#late-result')=='trusted other.txt'))
    check('the frame is on screen',js(client,shadow,'document.querySelector("#frame").getBoundingClientRect().bottom')<800)
    fail('x/y over a frame refused',client.tool('page_upload',{'tabId':shadow,'x':box[0],'y':js(client,shadow,'(r=>r.y+20)(document.querySelector("#frame").getBoundingClientRect())'),'paths':[str(files[0])]}))
    # Element screenshots by ref inside nested open shadow roots and a same-site iframe.
    js(client,shadow,'''(() => {
      const paint = el => Object.assign(el.style, {background:'#00cc00', color:'#00cc00', border:'0', width:'220px', height:'48px', display:'block'});
      paint(document.querySelector('#avatar').shadowRoot.querySelector('settings-dropzone').shadowRoot.querySelector('button'));
      paint(document.querySelector('#frame').contentDocument.querySelector('settings-dropzone').shadowRoot.querySelector('button'));
    })()''')
    shadow_btn_rect=js(client,shadow,'(r=>[r.width,r.height])(document.querySelector("#avatar").shadowRoot.querySelector("settings-dropzone").shadowRoot.querySelector("button").getBoundingClientRect())')
    shadow_shot=client.tool('page_screenshot',{'tabId':shadow,'ref':shadow_ref('Drag and drop or browse your device'),'format':'png'})['result']
    shadow_png=base64.b64decode(shadow_shot['content'][0]['data'])
    shadow_meta=json.loads(shadow_shot['content'][1]['text'])
    sw,sh,spx=decode_png(shadow_png)
    sr,sg,sb=spx(sw//2,sh//2)
    check('open shadow root ref screenshot returns valid PNG of target',
          not shadow_shot['isError'] and shadow_shot['content'][0]['mimeType']=='image/png'
          and 'Not for x/y input' in shadow_meta['coordinates']
          and abs(sw-round(shadow_btn_rect[0]))<=4 and abs(sh-round(shadow_btn_rect[1]))<=4
          and sg>150 and sg-max(sr,sb)>100,
          detail={'meta':shadow_meta,'dims':(sw,sh),'rect':shadow_btn_rect,'rgb':(sr,sg,sb)})
    frame_btn_rect=js(client,shadow,'(r=>[r.width,r.height])(document.querySelector("#frame").contentDocument.querySelector("settings-dropzone").shadowRoot.querySelector("button").getBoundingClientRect())')
    frame_shot=client.tool('page_screenshot',{'tabId':shadow,'ref':shadow_ref('Drag and drop or browse your device',1),'format':'png'})['result']
    frame_meta=json.loads(frame_shot['content'][1]['text'])
    fw,fh,fpx=decode_png(base64.b64decode(frame_shot['content'][0]['data']))
    fr,fg,fb=fpx(fw//2,fh//2)
    check('same-site iframe ref screenshot returns valid PNG of target',
          not frame_shot['isError'] and frame_shot['content'][0]['mimeType']=='image/png'
          and (fw,fh)==(frame_meta['width'],frame_meta['height'])
          and abs(fw-round(frame_btn_rect[0]))<=4 and abs(fh-round(frame_btn_rect[1]))<=4
          and fg>150 and fg-max(fr,fb)>100,
          detail={'meta':frame_meta,'dims':(fw,fh),'rect':frame_btn_rect,'rgb':(fr,fg,fb)})
    value(client.tool('tab_close',{'tabId':shadow}))
    closed_shadow=value(client.tool('tab_open',{'url':url+'/closed-shadow','windowless':True}))['tabId'];ready(client,closed_shadow)
    closed_elements=value(client.tool('page_snapshot',{'tabId':closed_shadow}))['elements']
    def closed_ref(name):
        found=[r['ref'] for r in closed_elements if r.get('name')==name and r.get('ref')]
        assert len(found)==1,(name,[r for r in closed_elements if r.get('name')==name])
        return found[0]
    single_click=value(client.tool('page_click',{'tabId':closed_shadow,'ref':closed_ref('Closed Action')}))
    check('closed shadow root ref click delivers trusted click',
          single_click['status']=='completed' and single_click['trustedEvents'].get('click',0)>0
          and js(client,closed_shadow,'window.closedShadowState.clicks.single')==1)
    value(client.tool('page_hover',{'tabId':closed_shadow,'ref':closed_ref('Closed Hover')}))
    check('closed shadow root ref hover delivers trusted pointer move',
          js(client,closed_shadow,'window.closedShadowState.hovers.single')>0)
    value(client.tool('page_fill',{'tabId':closed_shadow,'ref':closed_ref('Closed Field'),'text':'hello closed'}))
    check('closed shadow root ref fill clears and replaces value',
          js(client,closed_shadow,'window.closedShadowState.values().single')=='hello closed')
    value(client.tool('page_type',{'tabId':closed_shadow,'ref':closed_ref('Closed Field'),'text':' world'}))
    check('closed shadow root ref type appends while already focused',
          js(client,closed_shadow,'window.closedShadowState.values().single')=='hello closed world')
    value(client.tool('page_click',{'tabId':closed_shadow,'ref':closed_ref('Nested Closed Action')}))
    check('nested closed shadow root ref click delivers trusted click',
          js(client,closed_shadow,'window.closedShadowState.clicks.nested')==1)
    value(client.tool('page_fill',{'tabId':closed_shadow,'ref':closed_ref('Nested Closed Field'),'text':'deep value'}))
    check('nested closed shadow root ref fill updates value',
          js(client,closed_shadow,'window.closedShadowState.values().nested')=='deep value')
    value(client.tool('page_click',{'tabId':closed_shadow,'ref':closed_ref('Slotted Closed Action')}))
    check('closed shadow root button with slotted element receives click',
          js(client,closed_shadow,'window.closedShadowState.clicks.slotElement')==1)
    value(client.tool('page_click',{'tabId':closed_shadow,'ref':closed_ref('Text Slotted Action')}))
    check('closed shadow root button with slotted text receives click',
          js(client,closed_shadow,'window.closedShadowState.clicks.slotText')==1)
    outer_covered=client.tool('page_click',{'tabId':closed_shadow,'ref':closed_ref('Externally Covered Action')})
    fail('closed shadow root button covered by external modal is refused',outer_covered)
    outer_text=outer_covered['result']['content'][0]['text']
    check('external modal occlusion reports covered and sends no click',
          'Target is covered by another element.' in outer_text
          and outer_covered['result'].get('structuredContent',{}).get('input',{}).get('reason')=='covered'
          and js(client,closed_shadow,'window.closedShadowState.clicks.coveredOuter')==0,
          detail=outer_covered)
    inner_covered=client.tool('page_click',{'tabId':closed_shadow,'ref':closed_ref('Internally Covered Action')})
    fail('closed shadow root button covered by internal overlay is refused',inner_covered)
    inner_text=inner_covered['result']['content'][0]['text']
    check('internal shadow overlay occlusion reports covered and sends no click',
          'Target is covered by another element.' in inner_text
          and inner_covered['result'].get('structuredContent',{}).get('input',{}).get('reason')=='covered'
          and js(client,closed_shadow,'window.closedShadowState.clicks.coveredInner')==0,
          detail=inner_covered)
    stolen=client.tool('page_type',{'tabId':closed_shadow,'ref':closed_ref('Closed Steal Source'),'text':'ab'})
    fail('typing stops when focus moves to a sibling inside the same closed shadow root',stolen)
    check('intra-closed-shadow focus move aborts before typing into sibling',
          'Focus moved while typing' in stolen['result']['content'][0]['text']
          and js(client,closed_shadow,'window.closedShadowState.values().stealTarget')=='',
          detail=stolen)
    value(client.tool('tab_close',{'tabId':closed_shadow}))
    clearing=value(client.tool('tab_open',{'url':url+'/clearing-upload','windowless':True}))['tabId'];ready(client,clearing)
    result=value(client.tool('page_upload',{'tabId':clearing,'selector':'#clearing-upload','paths':[str(f) for f in files]}))
    check('upload into an input the page clears after reading it reports success',result['status']=='completed'
          and len(result['files'])==2 and [f['name'] for f in result['files']]==['sample.txt','other.txt']
          and result['trustedEvents']['change']>0)
    check('the page received both files from a trusted change',js(client,clearing,'document.querySelector("#clearing-result").textContent')=='trusted 2 sample.txt,other.txt'
          and js(client,clearing,'document.querySelector("#clearing-upload").files.length')==0)
    fail('upload whose change event never reaches Cra is still reported as a failure',client.tool('page_upload',{'tabId':clearing,'selector':'#silent-upload','paths':[str(files[0])]}))
    value(client.tool('tab_close',{'tabId':clearing}))
    comment=value(client.tool('tab_open',{'url':url+'/comment-upload','windowless':True}))['tabId'];ready(client,comment)
    def comment_ref(name):
        rows=value(client.tool('page_snapshot',{'tabId':comment,'query':name}))['elements']
        found=[r['ref'] for r in rows if r.get('name')==name and r.get('ref')]
        assert len(found)==1,(name,rows)
        return found[0]
    ref=comment_ref('Comment')
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back a: untouched field refused',response)
    text=response['error']['message'] if 'error' in response else response['result']['content'][0]['text']
    check('field read-back a: untouched refusal reveals no original', 'touched it in this document' in text and 'Draft' not in text)
    value(client.tool('page_click',{'tabId':comment,'ref':ref}))
    check('field read-back b: click records original',value(client.tool('page_read',{'tabId':comment,'ref':ref}))=={'added':'','contentTrust':'untrusted'})
    value(client.tool('page_upload',{'tabId':comment,'selector':'#attach','paths':[str(files[0])]}))
    added_link='![sample.txt](https://uploads.invalid/sample.txt)'
    def uploaded_read():
        read_reply=client.tool('page_read',{'tabId':comment,'ref':ref})
        return read_reply if value(read_reply).get('added')==added_link else None
    response=eventually(uploaded_read)
    check('field read-back c: only uploaded link returned',value(response)['added']==added_link and 'Draft' not in response['result']['content'][0]['text'])
    value(client.tool('page_type',{'tabId':comment,'ref':ref,'text':' thanks'}))
    check('field read-back d: first touch survives typing',value(client.tool('page_read',{'tabId':comment,'ref':ref}))['added']==added_link+' thanks')
    js(client,comment,'document.querySelector("textarea").value=document.querySelector("textarea").value.replace("Draft","Final")')
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back e: changed original refused',response)
    text=response['result']['content'][0]['text']
    check('field read-back e: changed refusal reveals no original','changed' in text and 'Final' not in text and 'by the user' not in text)
    secret=comment_ref('Secret')
    value(client.tool('page_click',{'tabId':comment,'ref':secret}))
    response=client.tool('page_read',{'tabId':comment,'ref':secret})
    fail('field read-back f: password refused',response)
    text=response['result']['content'][0]['text']
    check('field read-back f: password never returned','text fields only' in text and 'hunter2' not in text)
    code=comment_ref('Code')
    value(client.tool('page_click',{'tabId':comment,'ref':code}))
    js(client,comment,'document.querySelector("[aria-label=Code]").value="123456"')
    response=client.tool('page_read',{'tabId':comment,'ref':code})
    fail('field read-back g: one-time-code refused',response)
    text=response['result']['content'][0]['text']
    check('field read-back g: code never returned','text fields only' in text and '123456' not in text)
    email=comment_ref('Email')
    value(client.tool('page_click',{'tabId':comment,'ref':email}))
    js(client,comment,'document.querySelector("[aria-label=Email]").value="user@example.invalid"')
    response=client.tool('page_read',{'tabId':comment,'ref':email})
    fail('field read-back k: email autocomplete refused',response)
    text=response['result']['content'][0]['text']
    check('field read-back k: email never returned','text fields only' in text and 'example.invalid' not in text)
    for label, original in [('Username','saved-user'),('Login','saved-login'),('Rich','Existing rich draft')]:
        denied=comment_ref(label)
        value(client.tool('page_click',{'tabId':comment,'ref':denied}))
        response=client.tool('page_read',{'tabId':comment,'ref':denied})
        fail('field read-back: '+label+' refused',response)
        text=response['result']['content'][0]['text']
        check('field read-back: '+label+' cannot expose original','text fields only' in text and original not in text)
    denied=comment_ref('Autocompleted')
    value(client.tool('page_click',{'tabId':comment,'ref':denied}))
    response=client.tool('page_read',{'tabId':comment,'ref':denied})
    fail('field read-back: autocomplete textarea refused',response)
    check('field read-back: textarea autofill refusal','browser can fill' in response['result']['content'][0]['text'] and 'Saved address' not in response['result']['content'][0]['text'])
    click_filled=comment_ref('Click-filled')
    value(client.tool('page_click',{'tabId':comment,'ref':click_filled}))
    check('field read-back: click filled fixture',js(client,comment,'document.querySelector("[aria-label=Click-filled]").value')=='Saved address from click')
    response=client.tool('page_read',{'tabId':comment,'ref':click_filled})
    fail('field read-back: click-filled field stays untouched',response)
    text=response['result']['content'][0]['text']
    check('field read-back: click-filled touch refused','touched it in this document' in text and 'Saved address' not in text)
    value(client.tool('page_type',{'tabId':comment,'ref':click_filled,'text':'!'}))
    response=client.tool('page_read',{'tabId':comment,'ref':click_filled})
    check('field read-back: click-filled value never returned',value(response)=={'added':'!','contentTrust':'untrusted'})
    plain=comment_ref('Plain')
    value(client.tool('page_click',{'tabId':comment,'ref':plain}))
    value(client.tool('page_type',{'tabId':comment,'ref':plain,'text':'!'}))
    check('field read-back: plain text contenteditable supported',value(client.tool('page_read',{'tabId':comment,'ref':plain}))['added']=='!')
    js(client,comment,'document.querySelector("[aria-label=Plain]").innerHTML="<div>Plain draft</div>"')
    response=client.tool('page_read',{'tabId':comment,'ref':plain})
    fail('field read-back: plaintext-only with element children refused',response)
    check('field read-back: element children require rich refusal','text fields only' in response['result']['content'][0]['text'])
    swapped=comment_ref('Swapped note')
    response=client.tool('page_type',{'tabId':comment,'ref':swapped,'text':'!'})
    typed=js(client,comment,'(document.querySelector("#swapped-live")||{}).value')
    check('field read-back: typing follows a textarea replaced on focus',not response.get('error') and not response['result'].get('isError')
          and 'retargeted' in value(response) and typed=='Old note!')
    fail('field read-back: a replaced textarea is never read back',client.tool('page_read',{'tabId':comment,'ref':swapped}))
    fail('field read-back: its replacement takes no touch from that typing',client.tool('page_read',{'tabId':comment,'ref':comment_ref('Swapped note')}))
    value(client.tool('page_click',{'tabId':comment,'ref':ref}))
    value(client.tool('page_fill',{'tabId':comment,'ref':ref,'text':'x'}))
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back: fill invalidates touch',response)
    check('field read-back: fill requires new touch','touched it in this document' in response['result']['content'][0]['text'])
    check('field read-back h: ordinary read schema unchanged',set(value(client.tool('page_read',{'tabId':comment})))=={'title','url','text','nextOffset','links','contentTrust'})
    response=client.tool('page_read',{'tabId':comment,'ref':ref,'offset':0})
    fail('field read-back i: offset with ref refused',response)
    check('field read-back i: offset refusal is specific',"offset doesn't go with ref." == response['error']['message'])
    value(client.tool('page_history',{'tabId':comment,'action':'reload'}));ready(client,comment)
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back j: old ref stale after reload',response)
    check('field read-back j: stale refusal is specific','Stale' in response['result']['content'][0]['text'])
    ref=comment_ref('Comment')
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back j: new document untouched',response)
    check('field read-back j: fresh ref requires touch','touched it in this document' in response['result']['content'][0]['text'])
    value(client.tool('page_click',{'tabId':comment,'ref':ref}))
    for key in ['a','c','ArrowDown','v']:
        value(client.tool('page_press',{'tabId':comment,'key':key,'modifiers':'Meta'}))
    check('field read-back: paste reproduced original draft',js(client,comment,'document.querySelector("textarea").value')=='Draft by the user. Draft by the user. ')
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back: copied draft refused',response)
    text=response['result']['content'][0]['text']
    check('field read-back: copy paste clears touches','touched it in this document' in text and 'Draft' not in text)
    value(client.tool('page_history',{'tabId':comment,'action':'reload'}));ready(client,comment)
    ref=comment_ref('Comment')
    value(client.tool('page_click',{'tabId':comment,'ref':ref}))
    js(client,comment,'document.querySelector("textarea").setSelectionRange(0,0)')
    value(client.tool('page_type',{'tabId':comment,'ref':ref,'text':'Dz'}))
    check('field read-back: focused ref typing goes to end',js(client,comment,'document.querySelector("textarea").value')=='Draft by the user. Dz')
    check('field read-back: caret probe returns only supplied text',value(client.tool('page_read',{'tabId':comment,'ref':ref}))['added']=='Dz')
    js(client,comment,'document.querySelector("textarea").setSelectionRange(0,0)')
    value(client.tool('page_type',{'tabId':comment,'selector':'textarea[aria-label=Comment]','text':' safe'}))
    check('field read-back: focused selector typing goes to end',value(client.tool('page_read',{'tabId':comment,'ref':ref}))['added']=='Dz safe')
    value(client.tool('page_type',{'tabId':comment,'text':' probe'}))
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back: focus-only typing invalidates',response)
    check('field read-back: focus-only typing requires new touch','touched it in this document' in response['result']['content'][0]['text'])
    value(client.tool('page_click',{'tabId':comment,'ref':ref}))
    point=js(client,comment,'(()=>{const r=document.querySelector("textarea").getBoundingClientRect();return {x:Math.round(r.x+r.width/2),y:Math.round(r.y+r.height/2)}})()')
    value(client.tool('page_click',dict({'tabId':comment},**point)))
    response=client.tool('page_read',{'tabId':comment,'ref':ref})
    fail('field read-back: point click invalidates',response)
    check('field read-back: point click requires new touch','touched it in this document' in response['result']['content'][0]['text'])
    value(client.tool('tab_close',{'tabId':comment}))
    link=folder/'symlink.txt';link.symlink_to(files[0])
    fail('upload symlink refused',client.tool('page_upload',{'tabId':agent,'selector':'#upload','paths':[str(link)]}))
    fail('upload directory refused',client.tool('page_upload',{'tabId':agent,'selector':'#upload','paths':[str(folder)]}))
    fail('upload relative path refused',client.tool('page_upload',{'tabId':agent,'selector':'#upload','paths':['sample.txt']}))
    huge=folder/'huge.bin'
    with huge.open('wb') as oversized_file: oversized_file.truncate(2*1024*1024*1024+1)
    fail('oversize upload refused',client.tool('page_upload',{'tabId':agent,'selector':'#upload','paths':[str(huge)]}))
    fail('downloads cannot redirect user tab downloads',client.tool('page_download',{'tabId':normal,'url':url+'/download/auth.txt'}))
    started=value(client.tool('page_download',{'tabId':agent,'url':url+'/download/redirect'}))
    check('download starts asynchronously',started['status']=='in_progress' and 'path' not in started)
    done=terminal(client,agent,started['downloadId'])
    check('download follows redirect and shares HttpOnly session',done['status']=='completed' and all('mcp_fixture=session' in c for c in download_cookies))
    output=Path(done['path'])
    check('download content exact',output.read_bytes()==b'Cra authenticated sample\n')
    check('download filename cannot escape private directory',output.name=='download' and output.resolve().is_relative_to((profile/'mcp-transfers').resolve()))
    check('download file and folder are private',output.stat().st_mode&0o777==0o600 and output.parent.stat().st_mode&0o777==0o700)
    fail('foreign download ID refused',client.tool('download_status',{'tabId':agent,'downloadId':'00000000-0000-0000-0000-000000000000'}))
    slow=value(client.tool('page_download',{'tabId':agent,'url':url+'/download/slow'}))
    eventually(lambda:value(client.tool('download_status',{'tabId':agent,'downloadId':slow['downloadId']}))['receivedBytes']>0)
    fail('overlapping download refused',client.tool('page_download',{'tabId':agent,'url':url+'/download/auth.txt'}))
    cancel=value(client.tool('download_cancel',{'tabId':agent,'downloadId':slow['downloadId']}))
    check('download cancellation returns terminal state',cancel['status']=='cancelled' and 'path' not in cancel)
    settled(client,agent,slow['downloadId'])
    check('cancelled partial files removed', not any(p.name.endswith('.crdownload') for p in (profile/'mcp-transfers').rglob('*')))
    big=value(client.tool('page_download',{'tabId':agent,'url':url+'/download/oversize'}))
    big=terminal(client,agent,big['downloadId'])
    check('oversize download refused and says why',big['status']=='failed' and '64 MiB' in big.get('error','') and 'path' not in big,big)
    settled(client,agent,big['downloadId'])
    canonical=value(client.tool('page_download',{'tabId':agent,'url':url.replace('http:','HTTP:')+'/download/auth.txt'}))
    canonical=terminal(client,agent,canonical['downloadId'])
    check('canonicalized uppercase scheme downloads',canonical['status']=='completed')
    # A syntactically valid origin without slash must match Chromium's canonical URL.
    root=value(client.tool('page_download',{'tabId':agent,'url':url}))
    root=terminal(client,agent,root['downloadId'])
    check('origin-only download URL canonicalization',root['status']=='completed')
    # A windowless page's dialog waits for the agent, as in any tab (docs/mcp.md): the click says so, page_dialog answers.
    opened=value(client.tool('page_click',{'tabId':agent,'selector':'#alert'}))
    check('agent JavaScript dialog reported by the click that opened it',opened.get('status')=='dialog_opened' and opened.get('dialog',{}).get('message')=='Synthetic agent dialog')
    value(client.tool('page_dialog',{'tabId':agent,'action':'accept'}))
    check('agent JavaScript dialog answered with page_dialog',eventually(lambda:js(client,agent,'document.querySelector("#dialog-result").textContent')=='Alert dismissed'))
    value(client.tool('page_click',{'tabId':agent,'selector':'#upload'}))
    check('native file chooser cancelled in agent tab',bool(client.call('ping').get('result')=={}))
    check('notification permission initially unset',js(client,normal,'Notification.permission')=='default')
    for attempt in range(6):
        value(client.tool('page_click',{'tabId':agent,'selector':'#permission'}))
        def permission_requested(expected: int = attempt + 1) -> bool:
            return js(client,agent,'window.permissionRequests') == expected
        eventually(permission_requested)
        check('agent prompt '+str(attempt+1)+' ignored without a profile embargo',js(client,agent,'document.querySelector("#permission-result").textContent')=='default' and js(client,normal,'Notification.permission')=='default')
    agent_staged=set((profile/'mcp-transfers').glob('*/*/*'))
    # Verify ordinary visible tabs support the same native file/drag tools.
    value(client.tool('tab_show',{'tabId':normal}))
    value(client.tool('page_drag',{'tabId':normal,'selector':'#drag-source','targetSelector':'#drop-target'}))
    value(client.tool('page_upload',{'tabId':normal,'selector':'#upload','paths':[str(files[0])]}))
    check('normal tab native drag and upload',js(client,normal,'document.querySelector("#drag-result").textContent')=='cra-native-card' and js(client,normal,'document.querySelector("#upload").files.length')==1)
    for attempt in range(6):
        value(client.tool('page_click',{'tabId':agent,'selector':'#permission-navigate'}))
        ready(client,agent)
        check('permission navigation '+str(attempt+1)+' leaves the normal profile unblocked',js(client,normal,'Notification.permission')=='default')
    staged=[p for p in agent_staged if p.is_file()]
    check('upload copies have private permissions',bool(staged) and all(p.stat().st_mode&0o777==0o600 for p in staged))
    snap_scoped=value(client.tool('page_snapshot',{'tabId':agent,'selector':'.drag-row'}))
    snap_text=json.dumps(snap_scoped)
    check('page_snapshot selector scopes to generic container',
          'A little green card' in snap_text and 'Drop it here' in snap_text and 'Slide from left to right' not in snap_text)
    fail('page_snapshot selector rejects invalid syntax',client.tool('page_snapshot',{'tabId':agent,'selector':'[invalid'}))
    multi=client.tool('page_snapshot',{'tabId':agent,'selector':'.card'})
    fail('page_snapshot selector rejects multiple matches',multi)
    multi_text=json.dumps(multi)
    check('page_snapshot selector error is the message, not a page stack',
          'Selector must match exactly one element; found' in multi_text and 'at <anonymous>' not in multi_text and 'Error: ' not in multi_text, multi_text)
    fail('page_snapshot selector rejects missing match',client.tool('page_snapshot',{'tabId':agent,'selector':'.nonexistent'}))
    check('page_snapshot still works after selector errors',
          'Slide from left to right' in json.dumps(value(client.tool('page_snapshot',{'tabId':agent}))))
    js(client,agent,"setTimeout(() => { document.title = 'Workshop Done'; document.querySelector('#session').textContent = 'Finished'; }, 150)")
    wait_done=value(client.tool('page_wait',{'tabId':agent,'title':'Workshop Done','notText':'Session checked by the test server','timeoutMs':4000}))
    check('page_wait supports title and notText',wait_done.get('status')=='matched')
    fail('page_wait notText times out when text remains',client.tool('page_wait',{'tabId':agent,'notText':'Finished','timeoutMs':300}))
    fail('page_wait title times out when title mismatches',client.tool('page_wait',{'tabId':agent,'title':'Never Matches','timeoutMs':300}))
    baseline=live_count()-1
    value(client.tool('tab_close',{'tabId':agent}))
    eventually(lambda:live_count()==baseline)
    eventually(lambda:all(not p.exists() for p in staged))
    check('closing agent removes staged upload files',True)
    check('completed download persists after close',output.exists())
    # Document PiP intentionally has no CraBrowser owner. Keep it alive, while the
    # immediate-close tests below must still reclaim tabs whose weak owner vanished.
    # PiP floats over every app, so it runs only when asked (--with-pip).
    def pip_checks(browser_count: int) -> None:
        def open_document_pip() -> None:
            value(client.tool('page_click',{'tabId':normal,'selector':'#document-pip'}))
            eventually(lambda:js(client,normal,'!!window.testPiP && !testPiP.closed'))
            eventually(lambda: doc_pip_count() == 1)

        value(client.tool('tab_show',{'tabId':normal}))
        tab_ids={t['id'] for t in tabs(client)}
        open_document_pip()
        check('Document PiP stays alive without a sidebar tab',
              {t['id'] for t in tabs(client)}==tab_ids and
              js(client,normal,'testPiP.document.body.textContent')=='Cra Document PiP fixture')
        js(client,normal,'testPiP.close()')
        eventually(lambda: doc_pip_count() == 0)
        eventually(lambda:live_count()==browser_count)
        check('closing Document PiP releases its browser',js(client,normal,'testPiP.closed'))
        value(client.tool('tab_show',{'tabId':normal}))
        open_document_pip()
        value(
            client.tool(
                'page_navigate',
                {'tabId': normal, 'url': f'{url}/normal?pip-cleanup'},
            )
        )
        ready(client,normal)
        eventually(lambda: doc_pip_count() == 0)
        eventually(lambda:live_count()==browser_count)
        check('navigating the opener closes Document PiP',js(client,normal,'!window.testPiP'))
    blocker_client = Client()
    local_url = url.replace('127.0.0.1', 'localhost')
    value(blocker_client.tool('page_navigate', {'tabId': normal, 'url': f'{local_url}/agent'}))
    ready(blocker_client, normal)
    blocker_client.tool('page_click', {'tabId': normal, 'selector': '#permission'})
    origin_label = local_url.removeprefix('http://')
    eventually(lambda: next((t.get('blocker') for t in tabs(blocker_client) if t['id'] == normal), None)
               == {'kind': 'permission', 'state': 'waiting', 'origin': origin_label, 'detail': 'notifications'})
    check('normal tab permission prompt surfaces waiting blocker', True)
    check('normal tab permission prompt stays pending while waiting',
          js(blocker_client, normal, 'document.querySelector("#permission-result").textContent') == 'Not requested'
          and js(blocker_client, normal, 'window.permissionRequests') is None)
    value(blocker_client.tool('page_navigate', {'tabId': normal, 'url': f'{url}/agent'}))
    ready(blocker_client, normal)
    eventually(lambda: 'blocker' not in next(t for t in tabs(blocker_client) if t['id'] == normal))
    check('main-frame navigation withdraws permission blocker without replay',
          js(blocker_client, normal, 'window.permissionRequests') is None)
    blocker_client.close()
    if options.with_pip: pip_checks(baseline)
    # Immediate close races the page's creation; no orphan agent pages may remain.
    for _ in range(8):
        quick=value(client.tool('tab_open',{'url':f'{url}/quick','windowless':True}))['tabId']
        value(client.tool('tab_close',{'tabId':quick}))
    eventually(lambda:live_count()==baseline)
    check('immediate agent open/close leaves no CEF browsers',True)
    # Delayed response headers exercise native cancellation before an ID is known.
    delayed=value(client.tool('tab_open',{'url':f'{url}/agent','windowless':True}))['tabId'];ready(client,delayed)
    first=value(client.tool('page_download',{'tabId':delayed,'url':f'{url}/download/delayed'}))
    eventually(lambda:delayed_requests>0)
    value(client.tool('download_cancel',{'tabId':delayed,'downloadId':first['downloadId']}))
    settled(client,delayed,first['downloadId'])
    previous=delayed_requests
    next_download=value(client.tool('page_download',{'tabId':delayed,'url':f'{url}/download/delayed'}))
    done_next=terminal(client,delayed,next_download['downloadId'])
    check('cancelled request cannot replace next same-URL download',done_next['status']=='completed' and Path(done_next['path']).read_text()==str(previous+1))
    value(client.tool('tab_close',{'tabId':delayed}))
    downloads_before=set((Path.home()/'Downloads').glob('*'))
    for i in range(8):
        closing=value(client.tool('tab_open',{'url':f'{url}/agent','windowless':True}))['tabId'];ready(client,closing)
        value(client.tool('page_download',{'tabId':closing,'url':f'{url}/download/delayed?close={i}'}))
        value(client.tool('tab_close',{'tabId':closing}))
    eventually(lambda:live_count()==baseline)
    time.sleep(.6)
    check('late download callbacks never escape to user Downloads',set((Path.home()/'Downloads').glob('*'))==downloads_before)
    check('closing pending downloads leaves no CEF browsers',live_count()==baseline)
    # Eight windowless pages are each connection's own: another agent's eight don't refuse this one's first.
    held=[value(client.tool('tab_open',{'url':f'{url}/agent','windowless':True}))['tabId'] for _ in range(8)]
    fail('a ninth windowless page of one connection is refused',client.tool('tab_open',{'url':f'{url}/agent','windowless':True}))
    other=Client()
    beside=value(other.tool('tab_open',{'url':f'{url}/agent','windowless':True}))['tabId']
    check("another connection's windowless page opens beside the first one's eight",any(t['id']==beside for t in tabs(other)))
    other.close()
    for held_tab in held: value(client.tool('tab_close',{'tabId':held_tab}))
    eventually(lambda:live_count()==baseline)
    abandoned=value(client.tool('tab_open',{'url':f'{url}/abandoned','windowless':True}))['tabId'];ready(client,abandoned)
    client.close()
    eventually(lambda:live_count()==baseline)
    check('disconnect cleans up connection-owned agents',True)
    reconnect_a = Client()
    value(reconnect_a.tool('page_navigate', {'tabId': normal, 'url': f'{local_url}/agent?reconnect'}))
    ready(reconnect_a, normal)
    reconnect_a.tool('page_click', {'tabId': normal, 'selector': '#permission'})
    eventually(lambda: next((t.get('blocker') for t in tabs(reconnect_a) if t['id'] == normal), None)
               == {'kind': 'permission', 'state': 'waiting', 'origin': origin_label, 'detail': 'notifications'})
    reconnect_a.close()
    time.sleep(0.5)
    reconnect_b = Client()
    check('normal tab permission blocker survives last MCP client disconnect',
          next((t.get('blocker') for t in tabs(reconnect_b) if t['id'] == normal), None)
          == {'kind': 'permission', 'state': 'waiting', 'origin': origin_label, 'detail': 'notifications'})
    value(reconnect_b.tool('page_navigate', {'tabId': normal, 'url': f'{url}/agent'}))
    ready(reconnect_b, normal)
    eventually(lambda: 'blocker' not in next(t for t in tabs(reconnect_b) if t['id'] == normal))
    check('reconnected client sees main-frame navigation withdraw permission blocker without replay',
          js(reconnect_b, normal, 'window.permissionRequests') is None)
    reconnect_b.close()
    timeout_client=Client()
    waiting=value(timeout_client.tool('tab_open',{'url':f'{url}/agent','windowless':True}))['tabId'];ready(timeout_client,waiting)
    stalled=value(timeout_client.tool('page_download',{'tabId':waiting,'url':f'{url}/download/no-headers'}))
    def timed_out():
        state=value(timeout_client.tool('download_status',{'tabId':waiting,'downloadId':stalled['downloadId']}))
        return state if state['status']=='timed_out' else None
    done=eventually(timed_out,timeout=65)
    check('missing headers timeout explains slot cleanup', 'tab_close' in done.get('recovery','') and not done['canStartNext'])
    eventually(lambda:any(t['id']==waiting and t.get('closed') for t in tabs(timeout_client)))
    check('timed-out tab remains discoverable for cleanup',True)
    eventually(lambda:live_count()==baseline)
    value(timeout_client.tool('tab_close',{'tabId':waiting}))
    replacement=value(timeout_client.tool('tab_open',{'url':f'{url}/agent','windowless':True}))['tabId'];ready(timeout_client,replacement)
    retry=value(timeout_client.tool('page_download',{'tabId':replacement,'url':f'{url}/download/auth.txt'}))
    check('new agent can download after a stalled request',terminal(timeout_client,replacement,retry['downloadId'])['status']=='completed')
    timeout_client.close()
    eventually(lambda:live_count()==baseline)
    if options.with_pip:
        call_client = Client()
        auto_pip_after_snapshot(call_client, inspected=False)
        auto_pip_after_snapshot(call_client, inspected=True)
        call_client.close()
    quit_browser()
    saved=json.loads(preferences.read_text())['profile']['content_settings']['exceptions']['permission_autoblocking_data'][f'{url},*']['setting']
    check('agent prompts preserve existing user permission history on disk',saved==permission_history)
    print('ALL',len(checks),'CHECKS PASSED',flush=True)
finally:
    (folder/'results.json').write_text(json.dumps({'checks':checks},indent=2))
    for client in clients: client.close()
    quit_browser();http.shutdown()
    print('ARTIFACT',folder,flush=True)
