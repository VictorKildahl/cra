#!/usr/bin/env python3
"""Real-app MCP browser_repl regression suite and reproducible A/B benchmark harness.

Uses only an isolated temporary CRA_DATA_DIR and a deterministic local Python HTTP server
(zero external network).

Usage:
  python3 Tests/mcp_repl.py --app build/CraDev.app
  python3 Tests/mcp_repl.py --app build/CraDev.app --benchmark
  python3 Tests/mcp_repl.py --app build/CraDev.app --all --baseline-app /path/to/baseline/Cra.app
"""

import argparse
import base64
import http.server
import json
import os
from pathlib import Path
import plistlib
import re
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs, quote, urlparse


# ---------------------------------------------------------------------------
# Deterministic Benchmark Fixture Data (zero external network)
# ---------------------------------------------------------------------------

def build_catalog_pages():
    """Build 5 deterministic catalog pages (10 rows/page = 50 rows, with cross-page duplicate SKUs)."""
    # (sku, name, category, price, in_stock, tags)
    unique_items = [
        ("SKU-101", "Compute Node A1", "compute", 149.00, True, "featured,ssd"),
        ("SKU-102", "Archive Disk B2", "storage", 220.00, True, "bulk"),
        ("SKU-103", "Compute Node A3", "compute", 89.50, True, "clearance"),
        ("SKU-104", "Compute Cluster A4", "compute", 340.00, True, "featured,gpu"),
        ("SKU-105", "Switch Fabric N1", "network", 180.00, True, "core"),
        ("SKU-106", "Compute Blade A6", "compute", 275.25, False, "backorder"),
        ("SKU-107", "Compute Micro A7", "compute", 115.00, True, "edge"),
        ("SKU-108", "NVMe Array S3", "storage", 499.00, False, "featured"),
        ("SKU-109", "Compute Rack A9", "compute", 520.00, True, "featured,ha"),
        ("SKU-110", "Router Gateway N2", "network", 130.00, True, "edge"),
        ("SKU-111", "Compute Worker A11", "compute", 199.75, True, "standard"),
        ("SKU-112", "Tape Vault S4", "storage", 95.00, True, "clearance"),
        ("SKU-113", "Compute Core A13", "compute", 410.50, True, "featured"),
        ("SKU-114", "Compute Mini A14", "compute", 99.99, True, "budget"),
        ("SKU-115", "Load Balancer N3", "network", 310.00, True, "ha"),
        ("SKU-116", "Compute GPU A16", "compute", 890.00, True, "gpu,featured"),
        ("SKU-117", "Object Bucket S5", "storage", 160.00, True, "cloud"),
        ("SKU-118", "Compute Edge A18", "compute", 125.00, False, "edge"),
        ("SKU-119", "Compute Pro A19", "compute", 260.00, True, "standard"),
        ("SKU-120", "Firewall N4", "network", 215.00, False, "security"),
        ("SKU-121", "Compute Max A21", "compute", 640.00, True, "featured,gpu"),
        ("SKU-122", "Cache Drive S6", "storage", 145.00, True, "ssd"),
        ("SKU-123", "Compute Lite A23", "compute", 100.00, True, "boundary"),
        ("SKU-124", "Mesh Hub N5", "network", 75.00, True, "clearance"),
        ("SKU-125", "Compute Ultra A25", "compute", 780.50, True, "ha,gpu"),
        ("SKU-126", "Compute Node A26", "compute", 155.00, False, "backorder"),
        ("SKU-127", "Block Volume S7", "storage", 205.00, True, "ssd"),
        ("SKU-128", "Compute Pod A28", "compute", 230.00, True, "standard"),
        ("SKU-129", "Ingress Proxy N6", "network", 190.00, True, "core"),
        ("SKU-130", "Compute Grid A30", "compute", 450.00, True, "featured"),
        ("SKU-131", "Compute Nano A31", "compute", 65.00, True, "budget"),
        ("SKU-132", "Cold Tier S8", "storage", 110.00, True, "bulk"),
        ("SKU-133", "Compute Turbo A33", "compute", 315.00, True, "featured"),
        ("SKU-134", "Optical Link N7", "network", 280.00, True, "core"),
        ("SKU-135", "Compute Scale A35", "compute", 505.00, False, "backorder"),
        ("SKU-136", "Compute Prime A36", "compute", 290.00, True, "standard"),
        ("SKU-137", "Flash Pool S9", "storage", 370.00, True, "ssd"),
        ("SKU-138", "Compute Flex A38", "compute", 175.00, True, "edge"),
    ]
    # Add 12 cross-page duplicates to reach 50 total rows across 5 pages of 10 rows.
    duplicates = [
        unique_items[0],   # SKU-101 (qualifies)
        unique_items[3],   # SKU-104 (qualifies)
        unique_items[6],   # SKU-107 (qualifies)
        unique_items[8],   # SKU-109 (qualifies)
        unique_items[10],  # SKU-111 (qualifies)
        unique_items[12],  # SKU-113 (qualifies)
        unique_items[15],  # SKU-116 (qualifies)
        unique_items[18],  # SKU-119 (qualifies)
        unique_items[20],  # SKU-121 (qualifies)
        unique_items[22],  # SKU-123 (qualifies, price == 100.00 boundary)
        unique_items[1],   # SKU-102 (storage)
        unique_items[5],   # SKU-106 (out of stock)
    ]
    all_rows = unique_items[:10] + (
        unique_items[10:18] + duplicates[0:2]
    ) + (
        unique_items[18:25] + duplicates[2:5]
    ) + (
        unique_items[25:32] + duplicates[5:8]
    ) + (
        unique_items[32:38] + duplicates[8:12]
    )
    assert len(all_rows) == 50
    pages = [all_rows[i:i + 10] for i in range(0, 50, 10)]
    return pages


CATALOG_PAGES = build_catalog_pages()


def expected_task1_summary():
    """Ground truth for Task 1: category=='compute' AND inStock AND price>=100, deduplicated by SKU."""
    seen = {}
    for page in CATALOG_PAGES:
        for sku, _name, category, price, in_stock, _tags in page:
            if category == "compute" and in_stock and price >= 100.0:
                seen[sku] = price
    skus = sorted(seen.keys())
    total_cents = sum(round(seen[sku] * 100) for sku in skus)
    avg_price = round((total_cents / 100.0) / len(skus), 2)
    return {
        "count": len(skus),
        "totalPrice": round(total_cents / 100.0, 2),
        "avgPrice": avg_price,
        "skus": skus,
    }


PRICING_SHEET = [
    ("SKU-A1", 120.00),
    ("SKU-A2", 250.50),
    ("SKU-A3", 89.00),
    ("SKU-A4", 410.00),
    ("SKU-A5", 55.25),
    ("SKU-A6", 315.00),
    ("SKU-A7", 199.99),
    ("SKU-A8", 740.00),
]

AUDIT_SHEET = [
    ("SKU-A1", 120.00),
    ("SKU-A2", 210.00),   # delta +40.50
    ("SKU-A3", 89.00),
    ("SKU-A4", 410.00),
    ("SKU-A5", 48.00),    # delta +7.25
    ("SKU-A6", 315.00),
    ("SKU-A7", 119.99),   # delta +80.00
    ("SKU-A8", 740.00),
]


def expected_task3_reconciliation():
    source_map = dict(PRICING_SHEET)
    mismatches = []
    delta_cents = 0
    for sku, audit_price in AUDIT_SHEET:
        src_price = source_map[sku]
        diff = round(src_price * 100) - round(audit_price * 100)
        if diff != 0:
            mismatches.append(sku)
            delta_cents += diff
    return {
        "mismatches": sorted(mismatches),
        "mismatchCount": len(mismatches),
        "deltaTotal": f"{delta_cents / 100.0:.2f}",
    }


# ---------------------------------------------------------------------------
# Local Multi-Endpoint HTTP Test Station (NO external network)
# ---------------------------------------------------------------------------

class StationState:
    def __init__(self):
        self.lock = threading.Lock()
        self.order_attempts = {}
        self.audit_submissions = {}
        self.header_hits = []
        self.seen_paths = []
        self.abort_done = threading.Event()

    def next_order_attempt(self, run_id):
        with self.lock:
            n = self.order_attempts.get(run_id, 0) + 1
            self.order_attempts[run_id] = n
            return n

    def record_audit(self, run_id, payload):
        with self.lock:
            self.audit_submissions[run_id] = payload

    def record_header_hit(self, path, headers):
        with self.lock:
            self.header_hits.append((path, dict(headers)))

    def record_path(self, path):
        with self.lock:
            self.seen_paths.append(path)


def make_handler(station: StationState):
    class Handler(http.server.BaseHTTPRequestHandler):
        def _send(self, status, body, content_type="text/html; charset=utf-8", extra_headers=None):
            data = body.encode("utf-8") if isinstance(body, str) else body
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            if extra_headers:
                for k, v in extra_headers.items():
                    self.send_header(k, v)
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            parsed = urlparse(self.path)
            qs = parse_qs(parsed.query)
            station.record_path(self.path)

            if parsed.path == "/repl-home":
                html = (
                    "<!doctype html><meta charset='utf-8'><title>REPL Home Fixture</title>"
                    "<h1>REPL Fixture</h1>"
                    "<p id='intro'>Deterministic local fixture for browser_repl tests.</p>"
                    "<input id='note' type='text' value=''>"
                    "<button id='apply' type='button' onclick=\"document.querySelector('#out').textContent=document.querySelector('#note').value\">Apply</button>"
                    "<div id='out'>idle</div>"
                    "<a id='next' href='/repl-page2'>Go Page 2</a>"
                )
                self._send(200, html)
                return

            if parsed.path == "/repl-page2":
                self._send(200, "<!doctype html><meta charset='utf-8'><title>REPL Page 2</title><h1>Page Two</h1>")
                return

            if parsed.path == "/repl-noise":
                # Deterministic high-entropy canvas so each PNG is ~350-460 KB base64:
                # safely below the 750 KB single-image cap, while 3-4 PNGs exceed the 1 MiB MCP envelope.
                html = """<!doctype html><meta charset='utf-8'><title>REPL Noise Fixture</title>
<style>body{margin:0;background:#fff}</style>
<canvas id='noise' width='360' height='240'></canvas>
<div id='noise-ready'>INIT</div>
<script>
const c = document.getElementById('noise');
const ctx = c.getContext('2d');
const img = ctx.createImageData(360, 240);
let s = 0x12345678;
for (let i = 0; i < img.data.length; i += 4) {
  s ^= (s << 13); s >>>= 0;
  s ^= (s >>> 17); s >>>= 0;
  s ^= (s << 5); s >>>= 0;
  img.data[i] = s & 255;
  img.data[i + 1] = (s >>> 8) & 255;
  img.data[i + 2] = (s >>> 16) & 255;
  img.data[i + 3] = 255;
}
ctx.putImageData(img, 0, 0);
document.getElementById('noise-ready').textContent = 'READY';
</script>"""
                self._send(200, html)
                return

            if parsed.path == "/slow-page":
                time.sleep(0.35)
                self._send(200, "<!doctype html><meta charset='utf-8'><title>Slow Page</title><h1>Slow Loaded</h1>")
                return

            if parsed.path == "/api/headers-echo":
                lowered = {k.lower(): v for k, v in self.headers.items()}
                station.record_header_hit(self.path, lowered)
                payload = json.dumps({"path": self.path, "headers": lowered})
                self._send(200, payload, content_type="application/json", extra_headers={"X-Origin-Resp": "original"})
                return

            if parsed.path == "/api/abort-gate":
                station.abort_done.wait(timeout=10.0)
                self._send(200, json.dumps({"aborted": station.abort_done.is_set()}), content_type="application/json")
                return

            if parsed.path == "/api/secret-body":
                payload = json.dumps({"secretToken": "REPL_NETWORK_BODY_TOKEN_42", "ok": True})
                self._send(200, payload, content_type="application/json")
                return

            # Benchmark Task 1: 5-page catalog
            if parsed.path == "/bench/catalog":
                page_num = int(qs.get("page", ["1"])[0])
                page_num = max(1, min(len(CATALOG_PAGES), page_num))
                rows = CATALOG_PAGES[page_num - 1]
                items_html = []
                for sku, name, cat, price, in_stock, tags in rows:
                    stock_str = "in-stock" if in_stock else "out-of-stock"
                    items_html.append(
                        f"<article class='item' data-sku='{sku}' data-cat='{cat}' data-price='{price:.2f}' "
                        f"data-stock='{stock_str}' data-tags='{tags}'>"
                        f"ITEM|{sku}|{cat}|{price:.2f}|{stock_str}|{tags}|{name}"
                        f"</article>"
                    )
                next_link = (
                    f"<a id='next-page' href='/bench/catalog?page={page_num + 1}'>Next Page</a>"
                    if page_num < len(CATALOG_PAGES)
                    else "<span id='end-of-catalog'>END_OF_CATALOG</span>"
                )
                html = (
                    f"<!doctype html><meta charset='utf-8'><title>Catalog Page {page_num}</title>"
                    f"<h1>Catalog Page {page_num} of {len(CATALOG_PAGES)}</h1>"
                    f"<div id='catalog-list'>{''.join(items_html)}</div>"
                    f"<nav>{next_link}</nav>"
                )
                self._send(200, html)
                return

            # Benchmark Task 2: noisy static/telemetry + /api/orders transient 503 x2 -> 200
            if parsed.path == "/bench/orders":
                run_id = qs.get("run", ["default"])[0]
                html = f"""<!doctype html><meta charset='utf-8'><title>Orders Console ({run_id})</title>
<link rel="stylesheet" href="/static/noise-1.css?run={run_id}">
<h1>Orders Dashboard</h1>
<div id="order-status">Loading...</div>
<button id="retry-orders" type="button" onclick="loadOrders()">Retry Orders</button>
<script src="/static/noise-2.js?run={run_id}"></script>
<script>
const RUN_ID = {json.dumps(run_id)};
let attempt = 0;
async function fireNoise(tag) {{
  await Promise.all([
    fetch('/telemetry/ping?run=' + encodeURIComponent(RUN_ID) + '&tag=' + tag + '&n=1'),
    fetch('/telemetry/ping?run=' + encodeURIComponent(RUN_ID) + '&tag=' + tag + '&n=2'),
    fetch('/static/beacon.json?run=' + encodeURIComponent(RUN_ID) + '&tag=' + tag),
  ]);
}}
async function loadOrders() {{
  attempt += 1;
  document.getElementById('order-status').textContent = 'Fetching attempt ' + attempt + '...';
  await fireNoise('a' + attempt);
  const res = await fetch('/api/orders?run=' + encodeURIComponent(RUN_ID) + '&attempt=' + attempt);
  const data = await res.json();
  if (res.ok) {{
    document.getElementById('order-status').textContent =
      'CONFIRMED|' + data.orderId + '|' + data.total + '|attempt=' + data.attempt;
  }} else {{
    document.getElementById('order-status').textContent =
      'FAILED|' + res.status + '|attempt=' + data.attempt;
  }}
}}
window.addEventListener('DOMContentLoaded', () => {{ loadOrders(); }});
</script>"""
                self._send(200, html)
                return

            if parsed.path == "/static/noise-1.css":
                self._send(200, "body{font-family:sans-serif;margin:16px}", content_type="text/css")
                return
            if parsed.path == "/static/noise-2.js":
                self._send(200, "window.__noiseLoaded=true;", content_type="application/javascript")
                return
            if parsed.path == "/static/beacon.json" or parsed.path == "/telemetry/ping":
                self._send(200, '{"ok":true}', content_type="application/json")
                return
            if parsed.path == "/api/orders":
                run_id = qs.get("run", ["default"])[0]
                attempt = station.next_order_attempt(run_id)
                if attempt <= 2:
                    body = json.dumps({"error": "service_unavailable", "attempt": attempt, "run": run_id})
                    self._send(503, body, content_type="application/json")
                else:
                    body = json.dumps({
                        "orderId": "ORD-2026-9941",
                        "status": "confirmed",
                        "total": 4820,
                        "attempt": attempt,
                        "run": run_id,
                    })
                    self._send(200, body, content_type="application/json")
                return

            # Benchmark Task 3: Tab A pricing sheet + Tab B audit reconciliation form
            if parsed.path == "/bench/pricing":
                rows = "".join(
                    f"<div class='price-row'>PRICE|{sku}|{price:.2f}</div>"
                    for sku, price in PRICING_SHEET
                )
                html = (
                    "<!doctype html><meta charset='utf-8'><title>Source Pricing Sheet</title>"
                    f"<h1>Authoritative Pricing</h1><section id='pricing'>{rows}</section>"
                )
                self._send(200, html)
                return

            if parsed.path == "/bench/audit":
                run_id = qs.get("run", ["default"])[0]
                rows = "".join(
                    f"<div class='audit-row'>AUDIT|{sku}|{price:.2f}</div>"
                    for sku, price in AUDIT_SHEET
                )
                html = f"""<!doctype html><meta charset='utf-8'><title>Audit Reconciliation ({run_id})</title>
<h1>Audit Reconciliation</h1>
<section id="audit-table">{rows}</section>
<form id="audit-form" onsubmit="event.preventDefault(); submitAudit();">
  <label>Mismatched SKUs <input id="mismatch-skus" name="mismatchSkus" type="text"></label>
  <label>Delta Total <input id="delta-total" name="deltaTotal" type="text"></label>
  <button id="submit-audit" type="submit">Submit Audit</button>
</form>
<div id="audit-result">PENDING</div>
<script>
const RUN_ID = {json.dumps(run_id)};
async function submitAudit() {{
  const mismatchSkus = document.getElementById('mismatch-skus').value.trim();
  const deltaTotal = document.getElementById('delta-total').value.trim();
  const res = await fetch('/api/audit/submit?run=' + encodeURIComponent(RUN_ID), {{
    method: 'POST',
    headers: {{'Content-Type': 'application/json'}},
    body: JSON.stringify({{mismatchSkus, deltaTotal}})
  }});
  const data = await res.json();
  document.getElementById('audit-result').textContent = data.confirmation;
}}
</script>"""
                self._send(200, html)
                return

            self._send(404, "not found", content_type="text/plain")

        def do_POST(self):
            parsed = urlparse(self.path)
            qs = parse_qs(parsed.query)
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b"{}"
            if parsed.path == "/api/audit/submit":
                run_id = qs.get("run", ["default"])[0]
                body = json.loads(raw.decode("utf-8"))
                expected = expected_task3_reconciliation()
                submitted_skus = sorted(s.strip() for s in body.get("mismatchSkus", "").split(",") if s.strip())
                submitted_delta = body.get("deltaTotal", "").strip()
                ok = (submitted_skus == expected["mismatches"] and submitted_delta == expected["deltaTotal"])
                station.record_audit(run_id, {"ok": ok, "submitted": body})
                confirmation = (
                    f"AUDIT_ACCEPTED:{len(submitted_skus)}:{submitted_delta}"
                    if ok
                    else f"AUDIT_REJECTED:{submitted_skus}:{submitted_delta}"
                )
                self._send(200 if ok else 400, json.dumps({"ok": ok, "confirmation": confirmation}), content_type="application/json")
                return
            self._send(404, '{"error":"not_found"}', content_type="application/json")

        def log_message(self, *args):
            pass

    return Handler


# ---------------------------------------------------------------------------
# App Harness & MCP Client
# ---------------------------------------------------------------------------

class MCPClient:
    def __init__(self, executable: Path, socket_path: Path, name="repl-test", experimental=None):
        self.proc = subprocess.Popen(
            [str(executable), "--mcp", str(socket_path)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        self.next_id = 0
        self.tool_calls = 0
        self.response_bytes = 0
        self.init_params = {
            "protocolVersion": "2025-11-25",
            "capabilities": {"experimental": experimental} if experimental else {},
            "clientInfo": {"name": name, "version": "1"},
        }
        self.init_response = self.call("initialize", self.init_params)
        assert "result" in self.init_response, self.init_response
        self.proc.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
        self.proc.stdin.flush()

    def call_raw(self, method, params=None, timeout=135):
        self.next_id += 1
        request = {"jsonrpc": "2.0", "id": self.next_id, "method": method}
        if params is not None:
            request["params"] = params
        self.proc.stdin.write(json.dumps(request).encode("utf-8") + b"\n")
        self.proc.stdin.flush()
        ready, _, _ = select.select([self.proc.stdout], [], [], timeout)
        assert ready, f"MCP response timeout on {method}"
        line = self.proc.stdout.readline()
        if not line:
            stderr_out = self.proc.stderr.read().decode("utf-8", errors="replace") if self.proc.stderr else ""
            raise EOFError(f"MCP connection closed during {method}: {stderr_out}")
        response = json.loads(line)
        assert response.get("id") == self.next_id, (self.next_id, response)
        return response, len(line.rstrip(b"\r\n"))

    def call(self, method, params=None, timeout=135):
        resp, _ = self.call_raw(method, params=params, timeout=timeout)
        return resp

    def tool(self, name, arguments=None, timeout=135):
        self.tool_calls += 1
        resp, wire_len = self.call_raw("tools/call", {"name": name, "arguments": arguments or {}}, timeout=timeout)
        self.response_bytes += wire_len
        return resp

    def repl(self, code, args=None, reset=None, timeout_ms=None, timeout=135):
        params = {"code": code}
        if args is not None:
            params["args"] = args
        if reset is not None:
            params["reset"] = reset
        if timeout_ms is not None:
            params["timeoutMs"] = timeout_ms
        return self.tool("browser_repl", params, timeout=timeout)

    def close(self):
        if self.proc.poll() is None:
            try:
                self.proc.stdin.close()
            except Exception:
                pass
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.terminate()
                self.proc.wait(timeout=5)


def tool_json(response):
    assert not response.get("error"), response
    result = response["result"]
    assert not result.get("isError"), result
    return json.loads(result["content"][0]["text"])


def tool_error_text(response):
    if "error" in response:
        return response["error"].get("message", "")
    result = response.get("result", {})
    assert result.get("isError"), f"Expected error response, got: {response}"
    content = result.get("content") or []
    return "\n".join(c.get("text", "") for c in content if c.get("type") == "text")


def repl_payload(response):
    """Extract parsed JSON payload from a successful browser_repl response."""
    data = tool_json(response)
    if isinstance(data, dict) and "value" in data:
        return data
    return {"value": data}


def eventually(predicate, timeout=15.0, interval=0.1):
    deadline = time.monotonic() + timeout
    last_err = None
    while time.monotonic() < deadline:
        try:
            res = predicate()
            if res:
                return res
        except Exception as exc:
            last_err = exc
        time.sleep(interval)
    raise AssertionError(f"Condition timed out after {timeout}s (last_err={last_err})")


class CraInstance:
    def __init__(self, app: Path):
        self.app = app.resolve()
        with (self.app / "Contents/Info.plist").open("rb") as f:
            info = plistlib.load(f)
        self.executable = self.app / "Contents/MacOS" / info["CFBundleExecutable"]
        self.bundle_id = info["CFBundleIdentifier"]
        self.folder = Path(tempfile.mkdtemp(prefix="cra-mcp-repl-", dir="/tmp"))
        self.profile = self.folder / "data"
        self.profile.mkdir(mode=0o700)
        self.downloads_dir = self.folder / "downloads"
        self.downloads_dir.mkdir(mode=0o700)
        (self.profile / "settings.json").write_text(json.dumps({
            "hasSeenImportPrompt": True,
            "toolbarDefaultMigrated": True,
        }))
        self.commands = self.folder / "commands"
        self.commands.touch()
        self.socket_path = self.profile / "mcp.sock"
        self.log_path = self.folder / "browser.log"
        self.log_file = self.log_path.open("ab")
        self.process = None
        self.clients = []

    def command(self, value: str):
        with self.commands.open("a", encoding="utf-8") as f:
            f.write(value + "\n")

    def launch(self, allows_repl=True, allows_scripts=True, allows_history=False):
        env = dict(
            os.environ,
            CRA_DATA_DIR=str(self.profile),
            CRA_COMMAND_FILE=str(self.commands),
            CRA_TEST_BACKGROUND="1",
            CRA_WEBKIT_HOSTS="localhost",
            CRA_TEST_DOWNLOADS_DIR=str(self.downloads_dir),
        )
        argv = [
            str(self.executable),
            "-mcpEnabled", "YES",
            "-mcpApprovesAgents", "YES",
            "-mcpAllowsRepl", "YES" if allows_repl else "NO",
            "-mcpAllowsScripts", "YES" if allows_scripts else "NO",
        ]
        if allows_history:
            argv += ["-mcpAllowsHistory", "YES"]
        self.process = subprocess.Popen(argv, env=env, stdout=self.log_file, stderr=self.log_file)
        marker = f"pid {self.process.pid} reads commands from CRA_COMMAND_FILE".encode("utf-8")
        eventually(lambda: marker in self.log_path.read_bytes(), timeout=20)

        def listening():
            try:
                with socket.socket(socket.AF_UNIX) as probe:
                    probe.connect(str(self.socket_path))
                return True
            except OSError:
                return False

        eventually(listening, timeout=20)

    def connect(self, name="repl-test", experimental=None) -> MCPClient:
        c = MCPClient(self.executable, self.socket_path, name=name, experimental=experimental)
        self.clients.append(c)
        return c

    def cli_env(self):
        env = dict(os.environ, CRA_DATA_DIR=str(self.profile))
        env.pop("CRA_SESSION", None)
        return env

    def quit(self):
        for c in list(self.clients):
            c.close()
        self.clients.clear()
        if self.process is not None and self.process.poll() is None:
            self.command("cra://debug?quit=1")
            try:
                self.process.wait(timeout=20)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.process = None

    def cleanup(self):
        self.quit()
        try:
            self.log_file.close()
        except Exception:
            pass
        shutil.rmtree(self.folder, ignore_errors=True)


# ---------------------------------------------------------------------------
# Regression Suite
# ---------------------------------------------------------------------------

def run_regressions(cra: CraInstance, base_url: str, station: StationState):
    checks = []

    def check(name, condition, detail=None):
        assert condition, name if detail is None else f"{name}: {detail}"
        checks.append(name)
        print(f"PASS {name}", flush=True)

    # 1. Standard handshake vs Compact handshake (cra.replOnly: {})
    client = cra.connect(name="repl-main")
    std_list_resp, std_wire_bytes = client.call_raw("tools/list")
    std_tools = std_list_resp["result"]["tools"]
    std_names = {t["name"] for t in std_tools}
    check(
        "standard tools/list includes browser_repl (41 tools with history off)",
        len(std_tools) == 41 and "browser_repl" in std_names,
        {"count": len(std_tools), "wire_bytes": std_wire_bytes},
    )

    compact_client = cra.connect(name="repl-compact", experimental={"cra.replOnly": {}})
    compact_exp = compact_client.init_response["result"].get("capabilities", {}).get("experimental", {})
    compact_list_resp, compact_wire_bytes = compact_client.call_raw("tools/list")
    compact_tools = compact_list_resp["result"]["tools"]
    compact_names = [t["name"] for t in compact_tools]
    check(
        "compact handshake negotiates cra.replOnly and advertises only browser_repl",
        isinstance(compact_exp.get("cra.replOnly"), dict)
        and compact_names == ["browser_repl"]
        and compact_wire_bytes < std_wire_bytes // 10,
        {"exp": compact_exp, "names": compact_names, "compact_bytes": compact_wire_bytes, "std_bytes": std_wire_bytes},
    )
    compact_tabs = tool_json(compact_client.tool("tabs_list"))
    check("compact mode still allows direct tools/call for other enabled tools", isinstance(compact_tabs, list))

    # 2. Verify -mcpAllowsRepl YES launch override does NOT persist to mcp.json when another setting changes
    cra.command("cra://debug?mcpScripts=off")
    eventually(lambda: "page_evaluate" not in {t["name"] for t in client.call("tools/list")["result"]["tools"]})
    cra.command("cra://debug?mcpScripts=on")
    eventually(lambda: "page_evaluate" in {t["name"] for t in client.call("tools/list")["result"]["tools"]})
    mcp_json_path = cra.profile / "mcp.json"
    eventually(lambda: mcp_json_path.exists())
    saved_mcp = json.loads(mcp_json_path.read_text(encoding="utf-8"))
    check(
        "-mcpAllowsRepl YES does not persist allowsRepl=true to mcp.json on unrelated setting save",
        saved_mcp.get("allowsRepl", False) is False,
        saved_mcp,
    )

    # 3. Basic browser_repl execution, args, console logs, contentTrust, cra.help()
    basic_resp = client.repl(
        "console.log('hello', args.tag); return { sum: args.a + args.b, frozen: Object.isFrozen(args) };",
        args={"a": 19, "b": 23, "tag": "repl"},
    )
    basic = repl_payload(basic_resp)
    basic_sc = basic_resp["result"].get("structuredContent", {})
    check(
        "basic browser_repl returns value, passes frozen args, captures console.log, marks contentTrust=untrusted",
        basic["value"] == {"sum": 42, "frozen": True}
        and any("hello" in str(entry) for entry in basic.get("logs", []))
        and basic.get("contentTrust") == "untrusted"
        and basic_sc.get("contentTrust") == "untrusted",
        {"basic": basic, "structuredContent": basic_sc},
    )

    help_res = repl_payload(client.repl("return { all: cra.help(), read: cra.help('page_read'), hasWithTab: typeof cra.withTab !== 'undefined' };"))
    help_names = {entry["name"] for entry in help_res["value"]["all"] if isinstance(entry, dict) and "name" in entry}
    check(
        "cra.help() lists allowed enabled tools (incl. folder_* & exports) and excludes disallowed tools (and no withTab)",
        "tabs_list" in help_names
        and "page_read" in help_names
        and "folder_create" in help_names
        and "page_pdf" in help_names
        and "page_download" in help_names
        and "page_batch" not in help_names
        and "browser_repl" not in help_names
        and "tab_handoff" not in help_names
        and "page_upload" not in help_names
        and help_res["value"]["hasWithTab"] is False
        and (help_res["value"].get("read") or {}).get("name") == "page_read",
        (sorted(help_names)[:15], help_res["value"].get("read"), help_res["value"]["hasWithTab"]),
    )

    # 4. state persistence, multi-owner isolation, and reset: true
    other = cra.connect(name="repl-other")
    s1 = repl_payload(client.repl("state.n = (state.n || 0) + 1; state.owner = 'main'; return state;"))
    s2 = repl_payload(client.repl("state.n = (state.n || 0) + 1; return state;"))
    o1 = repl_payload(other.repl("state.n = (state.n || 0) + 10; state.owner = 'other'; return state;"))
    check(
        "state persists per client and isolates across clients",
        s1["value"] == {"n": 1, "owner": "main"}
        and s2["value"] == {"n": 2, "owner": "main"}
        and o1["value"] == {"n": 10, "owner": "other"},
        (s1, s2, o1),
    )
    s_reset = repl_payload(client.repl("return { keys: Object.keys(state), n: state.n ?? null };", reset=True))
    o2 = repl_payload(other.repl("return state;"))
    check(
        "reset=true clears only caller state without affecting other clients",
        s_reset["value"] == {"keys": [], "n": None} and o2["value"] == {"n": 10, "owner": "other"},
        (s_reset, o2),
    )

    # 5. Explicit tab_open + try/finally tab_close, sidebar folder control, and screenshot saveToFile=true
    tabs_before = {t["id"] for t in tool_json(client.tool("tabs_list"))}
    tab_ok = repl_payload(client.repl(
        """
        const { tabId } = await cra.tab_open({ url: args.url, windowless: true });
        try {
          await cra.page_wait({ tabId, selector: '#intro' });
          const doc = await cra.page_read({ tabId });
          const shot = await cra.page_screenshot({ tabId, saveToFile: true });
          return { tabId, title: doc.title, hasIntro: doc.text.includes('Deterministic local fixture'), savedPath: shot.path };
        } finally {
          await cra.tab_close({ tabId });
        }
        """,
        args={"url": base_url + "/repl-home"},
    ))
    tabs_after_ok = {t["id"] for t in tool_json(client.tool("tabs_list"))}
    check(
        "explicit tab_open + try/finally tab_close reads page, saves screenshot, and closes tab cleanly",
        tab_ok["value"]["title"] == "REPL Home Fixture"
        and tab_ok["value"]["hasIntro"] is True
        and isinstance(tab_ok["value"].get("savedPath"), str)
        and Path(tab_ok["value"]["savedPath"]).is_file()
        and tab_ok["value"]["tabId"] not in tabs_after_ok
        and tabs_after_ok == tabs_before
        and tab_ok["summary"].get("closedTabs") == [tab_ok["value"]["tabId"]]
        and "unclosedTabs" not in tab_ok["summary"],
        (tab_ok, tabs_before, tabs_after_ok),
    )

    tab_err = client.repl(
        """
        const { tabId } = await cra.tab_open({ url: args.url, windowless: true });
        try {
          await cra.page_wait({ tabId, selector: '#intro' });
          throw new Error('intentional_repl_error');
        } finally {
          await cra.tab_close({ tabId });
        }
        """,
        args={"url": base_url + "/repl-home"},
    )
    tabs_after_err = {t["id"] for t in tool_json(client.tool("tabs_list"))}
    tab_err_repl = tab_err["result"].get("structuredContent", {}).get("repl", {})
    check(
        "try/finally closes tab when script throws",
        tab_err["result"].get("isError") is True
        and "intentional_repl_error" in tool_error_text(tab_err)
        and tabs_after_err == tabs_before
        and len(tab_err_repl.get("closedTabs", [])) == 1
        and "unclosedTabs" not in tab_err_repl,
        (tab_err, tabs_after_err),
    )

    # 5b. Unclosed tab reporting on thrown error, timeout (killing helper before finally), and intentional keep on success
    leak_err = client.repl(
        """
        const { tabId } = await cra.tab_open({ url: args.url, windowless: true });
        await cra.page_wait({ tabId, selector: '#intro' });
        throw new Error('leak_before_cleanup');
        """,
        args={"url": base_url + "/repl-home"},
    )
    leak_err_repl = leak_err["result"].get("structuredContent", {}).get("repl", {})
    leak_err_tabs = leak_err_repl.get("unclosedTabs", [])
    leak_err_text = tool_error_text(leak_err)
    check(
        "thrown script reports unclosed tab in structuredContent.repl and plain text",
        leak_err["result"].get("isError") is True
        and len(leak_err_tabs) == 1
        and leak_err_repl.get("unclosedTabsTotal") == 1
        and f"Unclosed tab opened by this run: {leak_err_tabs[0]}." in leak_err_text,
        (leak_err_repl, leak_err_text),
    )
    for tid in leak_err_tabs:
        client.tool("tab_close", {"tabId": tid})

    leak_timeout = client.repl(
        """
        const { tabId } = await cra.tab_open({ url: args.url, windowless: true });
        try {
          await cra.sleep(5000);
        } finally {
          await cra.tab_close({ tabId });
        }
        """,
        args={"url": base_url + "/repl-home"},
        timeout_ms=1000,
    )
    leak_timeout_repl = leak_timeout["result"].get("structuredContent", {}).get("repl", {})
    leak_timeout_tabs = leak_timeout_repl.get("unclosedTabs", [])
    leak_timeout_text = tool_error_text(leak_timeout)
    check(
        "timed-out script reports unclosed tab even when finally never runs",
        leak_timeout["result"].get("isError") is True
        and len(leak_timeout_tabs) == 1
        and f"Unclosed tab opened by this run: {leak_timeout_tabs[0]}." in leak_timeout_text,
        (leak_timeout_repl, leak_timeout_text),
    )
    for tid in leak_timeout_tabs:
        client.tool("tab_close", {"tabId": tid})

    kept_resp = client.repl(
        """
        const { tabId } = await cra.tab_open({ url: args.url, windowless: true });
        return { tabId };
        """,
        args={"url": base_url + "/repl-home"},
    )
    kept_body = repl_payload(kept_resp)
    kept_id = kept_body["value"]["tabId"]
    check(
        "successful run with intentionally kept tab reports unclosedTabs without plain-text warning",
        kept_body["summary"].get("unclosedTabs") == [kept_id]
        and len(kept_resp["result"].get("content", [])) == 1,
        kept_resp,
    )
    client.tool("tab_close", {"tabId": kept_id})

    folder_res = repl_payload(client.repl(
        """
        await cra.folder_create({ name: 'ReplTempFolder' });
        await cra.folder_rename({ folder: 'ReplTempFolder', name: 'ReplRenamedFolder' });
        await cra.folder_delete({ folder: 'ReplRenamedFolder' });
        return { ok: true };
        """
    ))
    check(
        "browser_repl can orchestrate sidebar folder_create, folder_rename, and folder_delete",
        folder_res["value"] == {"ok": True},
        folder_res,
    )

    # 6. Disallowed tools inside REPL: page_batch, browser_repl recursion, tab_handoff, page_upload
    raw_refusals = repl_payload(client.repl(
        """
        const batch = await cra.callRaw('page_batch', { tabId: 'x', steps: [] });
        const self = await cra.callRaw('browser_repl', { code: 'return 1;' });
        const handoff = await cra.callRaw('tab_handoff', { tabId: 'x', action: 'status' });
        const upload = await cra.callRaw('page_upload', { tabId: 'x', selector: 'input', paths: ['/tmp/a'] });
        return { batch, self, handoff, upload };
        """
    ))["value"]
    check(
        "cra.page_batch refused via callRaw",
        raw_refusals["batch"].get("ok") is False and "page_batch" in str(raw_refusals["batch"].get("error", {})),
        raw_refusals["batch"],
    )
    check(
        "browser_repl recursion refused via callRaw",
        raw_refusals["self"].get("ok") is False and "recursive" in str(raw_refusals["self"].get("error", {})).lower(),
        raw_refusals["self"],
    )
    check(
        "tab_handoff and page_upload refused via callRaw",
        raw_refusals["handoff"].get("ok") is False
        and "tab_handoff" in str(raw_refusals["handoff"].get("error", {}))
        and raw_refusals["upload"].get("ok") is False
        and "page_upload" in str(raw_refusals["upload"].get("error", {})),
        (raw_refusals["handoff"], raw_refusals["upload"]),
    )

    # 7. allowsScripts=false blocks page_evaluate, page_mock, browser_headers, page_network(body:true) inside REPL
    net_tab = tool_json(client.tool("tab_open", {"url": base_url + "/repl-home", "windowless": True, "captureNetwork": True}))["tabId"]
    tool_json(client.tool("page_wait", {"tabId": net_tab, "selector": "#intro"}))
    # Trigger a fetch while scripts are on so network log has an entry to inspect with body=true later.
    tool_json(client.tool("page_evaluate", {"tabId": net_tab, "expression": "fetch('/api/secret-body').then(r => r.text())"}))
    req_id = eventually(lambda: next(
        (r["id"] for r in tool_json(client.tool("page_network", {"tabId": net_tab}))["requests"] if "/api/secret-body" in r["url"]),
        None,
    ))

    # Seed REPL state so we also verify permission narrowing (mcpScripts=off) clears state.
    repl_payload(client.repl("state.beforeRevoke = 'secret'; return state;"))
    cra.command("cra://debug?mcpScripts=off")
    eventually(lambda: "page_evaluate" not in {t["name"] for t in client.call("tools/list")["result"]["tools"]})
    try:
        gated_res = repl_payload(client.repl(
            """
            const out = { stateCleared: state.beforeRevoke === undefined };
            for (const [label, tool, toolArgs] of [
              ['page_evaluate', 'page_evaluate', { tabId: args.tabId, expression: '1+1' }],
              ['page_mock', 'page_mock', { tabId: args.tabId, action: 'list' }],
              ['browser_headers', 'browser_headers', { action: 'list' }],
            ]) {
              const raw = await cra.callRaw(tool, toolArgs);
              out[label] = raw && raw.ok === false
                ? String((raw.error && raw.error.message) || raw.error || 'refused')
                : 'UNEXPECTED_SUCCESS';
            }
            try {
              await cra.page_network({ tabId: args.tabId, id: args.reqId, body: true });
              out.page_network_body = 'UNEXPECTED_SUCCESS';
            } catch (e) {
              out.page_network_body = String(e && e.message ? e.message : e);
            }
            const read = await cra.page_read({ tabId: args.tabId });
            out.readOk = read.title === 'REPL Home Fixture';
            return out;
            """,
            args={"tabId": net_tab, "reqId": req_id},
        ))
        gv = gated_res["value"]
        check(
            "allowsScripts=false clears REPL state and blocks evaluate/mock/headers/network(body=true) while reads work",
            gv.get("stateCleared") is True
            and all(gv[k] != "UNEXPECTED_SUCCESS" for k in ("page_evaluate", "page_mock", "browser_headers", "page_network_body"))
            and "REPL_NETWORK_BODY_TOKEN_42" not in json.dumps(gv)
            and gv["readOk"] is True,
            gv,
        )
    finally:
        cra.command("cra://debug?mcpScripts=on")
        eventually(lambda: "page_evaluate" in {t["name"] for t in client.call("tools/list")["result"]["tools"]})
        tool_json(client.tool("tab_close", {"tabId": net_tab}))

    # 8. browser_headers Abort mid-REPL / during queued set regression
    hdr_tab = tool_json(client.tool("tab_open", {"url": base_url + "/repl-home", "select": True}))["tabId"]
    tool_json(client.tool("page_wait", {"tabId": hdr_tab, "selector": "#intro"}))
    abort_result = {}

    station.abort_done.clear()

    def run_header_repl():
        abort_result["response"] = client.repl(
            """
            const first = await cra.browser_headers({
              action: 'set',
              id: 'repl-abort-rule',
              domains: ['*'],
              requestHeaders: { 'X-Repl-Abort-Test': 'phase1' }
            });
            const echo1 = await cra.page_evaluate({
              tabId: args.tabId,
              expression: "fetch('/api/headers-echo?phase=1').then(r => r.json())"
            });
            // Block deterministically until the test harness triggers user banner Abort and observes ruleCount==0.
            await cra.page_evaluate({
              tabId: args.tabId,
              expression: "fetch('/api/abort-gate').then(r => r.json())"
            });
            let secondErr = null;
            try {
              await cra.browser_headers({
                action: 'set',
                id: 'repl-abort-rule-2',
                domains: ['*'],
                requestHeaders: { 'X-Repl-Abort-Test': 'phase2' }
              });
            } catch (e) {
              secondErr = String(e && e.message ? e.message : e);
            }
            const echo2 = await cra.page_evaluate({
              tabId: args.tabId,
              expression: "fetch('/api/headers-echo?phase=2').then(r => r.json())"
            });
            return { first, echo1: echo1.result.value, secondErr, echo2: echo2.result.value };
            """,
            args={"tabId": hdr_tab},
            timeout_ms=15000,
        )

    t_hdr = threading.Thread(target=run_header_repl, daemon=True)
    t_hdr.start()
    # Wait until phase=1 hit confirms the rule actually injected phase1, then trigger user banner Abort mid-REPL.
    eventually(
        lambda: any(
            "/api/headers-echo?phase=1" in p and hdrs.get("x-repl-abort-test") == "phase1"
            for p, hdrs in station.header_hits
        ),
        timeout=10,
    )
    log_offset = cra.log_path.stat().st_size if cra.log_path.exists() else 0
    cra.command(f"cra://debug?headerBanner=abort&tab={hdr_tab}")
    eventually(
        lambda: cra.log_path.exists()
        and b"browser_headers session DNR applied: 0 rule(s)" in cra.log_path.read_bytes()[log_offset:],
        timeout=10,
    )
    station.abort_done.set()
    t_hdr.join(timeout=20)
    assert "response" in abort_result, "Header abort REPL thread did not finish"
    abort_resp = abort_result["response"]
    abort_summary = (abort_resp.get("result", {}).get("structuredContent", {}) or {}).get("repl", {})
    hdr_list_after = tool_json(client.tool("browser_headers", {"action": "list"}))
    echo_after = tool_json(client.tool("page_evaluate", {
        "tabId": hdr_tab,
        "expression": "fetch('/api/headers-echo?phase=after').then(r => r.json())",
    }))["result"]["value"]
    abort_is_err = bool(abort_resp.get("result", {}).get("isError"))
    abort_val = repl_payload(abort_resp)["value"] if not abort_is_err else {}
    second_err = abort_val.get("secondErr") if isinstance(abort_val, dict) else None
    check(
        "browser_headers Abort mid-REPL applies phase1, blocks phase2 set, clears rules, and sets headerOverridesAborted=true",
        not abort_is_err
        and abort_summary.get("headerOverridesAborted") is True
        and isinstance(abort_val, dict)
        and abort_val.get("echo1", {}).get("headers", {}).get("x-repl-abort-test") == "phase1"
        and isinstance(second_err, str)
        and "abort" in second_err.lower()
        and hdr_list_after.get("ruleCount") == 0
        and "x-repl-abort-test" not in echo_after.get("headers", {})
        and "x-repl-abort-test" not in abort_val.get("echo2", {}).get("headers", {}),
        {"resp": abort_resp, "summary": abort_summary, "list_after": hdr_list_after, "echo_after": echo_after},
    )
    tool_json(client.tool("tab_close", {"tabId": hdr_tab}))

    # 9. Piped `Cra --mcp` half-close (SHUT_WR) completes cleanly for browser_repl
    piped_msgs = [
        {
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "repl-eof", "version": "1"}},
        },
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": {"name": "browser_repl", "arguments": {"code": "await cra.sleep(200); const ts = await cra.tabs_list(); return { ok: true, count: ts.length };"}},
        },
    ]
    eof_proc = subprocess.run(
        [str(cra.executable), "--mcp", str(cra.socket_path)],
        input=b"".join(json.dumps(m).encode("utf-8") + b"\n" for m in piped_msgs),
        capture_output=True,
        timeout=25,
    )
    eof_replies = [json.loads(line) for line in eof_proc.stdout.splitlines() if line.strip()]
    eof_call = next((r for r in eof_replies if r.get("id") == 2), None)
    check(
        "piped Cra --mcp half-close (SHUT_WR) drains browser_repl cleanly",
        eof_proc.returncode == 0
        and eof_call is not None
        and not eof_call.get("result", {}).get("isError", True)
        and json.loads(eof_call["result"]["content"][0]["text"])["value"]["ok"] is True,
        {"rc": eof_proc.returncode, "replies": eof_replies, "stderr": eof_proc.stderr.decode(errors="replace")},
    )

    # 9b. The same half-close is how an agent that crashed looks: its script may finish reading, but not go on clicking.
    piped_click = json.loads(json.dumps(piped_msgs))
    piped_click[-1]["params"]["arguments"]["code"] = (
        f"const t = await cra.tab_open({{ url: {json.dumps(base_url + '/repl-home')}, windowless: true }}); "
        "await cra.sleep(300); "
        "const r = await cra.callRaw('page_click', { tabId: t.tabId, selector: 'body' }); "
        "return { clicked: r.ok, tabs: (await cra.tabs_list()) !== null };"
    )
    click_proc = subprocess.run(
        [str(cra.executable), "--mcp", str(cra.socket_path)],
        input=b"".join(json.dumps(m).encode("utf-8") + b"\n" for m in piped_click),
        capture_output=True,
        timeout=40,
    )
    click_replies = [json.loads(line) for line in click_proc.stdout.splitlines() if line.strip()]
    click_call = next((r for r in click_replies if r.get("id") == 2), None)
    check(
        "a script stops clicking once its client has closed its side",
        click_call is not None
        and not click_call.get("result", {}).get("isError", True)
        and json.loads(click_call["result"]["content"][0]["text"])["value"] == {"clicked": False, "tabs": True},
        {"replies": click_replies, "stderr": click_proc.stderr.decode(errors="replace")},
    )

    # 10. `cra` CLI --json and plain-text safety notice visibility
    cli_json = subprocess.run(
        [str(cra.executable), "--cli", "--json", "browser_repl", "code=return { cli: 'ok', n: 7 };"],
        env=cra.cli_env(),
        capture_output=True,
        text=True,
        timeout=25,
    )
    cli_payload = json.loads(cli_json.stdout) if cli_json.stdout.strip() else {}
    check(
        "cra CLI --json browser_repl returns ok envelope",
        cli_json.returncode == 0
        and cli_payload.get("ok") is True
        and cli_payload.get("result", {}).get("value") == {"cli": "ok", "n": 7},
        {"rc": cli_json.returncode, "out": cli_json.stdout, "err": cli_json.stderr},
    )

    # Trigger a real safety notice (in-flight subcall interrupted by REPL timeout -> unknownOutcomesTotal >= 1
    # -> plainTextNotice() emits "Safety notice (sideEffects=unknown): ...").
    cli_notice_code = (
        f"const t = await cra.tab_open({{ url: {json.dumps(base_url + '/repl-home')}, windowless: true }}); "
        "await cra.page_wait({ tabId: t.tabId, selector: '#never-appears-safety-notice', timeoutMs: 10000 }); "
        "return t;"
    )
    cli_plain = subprocess.run(
        [str(cra.executable), "--cli", "browser_repl", f"code={cli_notice_code}", "timeoutMs=1100"],
        env=cra.cli_env(),
        capture_output=True,
        text=True,
        timeout=25,
    )
    combined_plain = (cli_plain.stdout + "\n" + cli_plain.stderr).lower()
    check(
        "cra CLI plain-text surfaces Safety notice when REPL times out with an in-flight call",
        cli_plain.returncode != 0
        and "safety notice" in combined_plain
        and "unknown outcome" in combined_plain,
        {"rc": cli_plain.returncode, "stdout": cli_plain.stdout, "stderr": cli_plain.stderr},
    )

    # 11. browser_repl screenshot handles, implicit image attachment, caps, omission, and CLI --json extraction
    def image_blocks(response):
        return [c for c in response.get("result", {}).get("content", []) if c.get("type") == "image"]

    def is_valid_image_bytes(raw: bytes, mime_type: str) -> bool:
        if mime_type == "image/jpeg":
            return raw.startswith(b"\xff\xd8\xff")
        if mime_type == "image/png":
            return raw.startswith(b"\x89PNG\r\n\x1a\n")
        return False

    shot_tab = tool_json(client.tool("tab_open", {"url": base_url + "/repl-home", "windowless": True}))["tabId"]
    noise_tab = tool_json(client.tool("tab_open", {
        "url": base_url + "/repl-noise",
        "windowless": True,
        "width": 640,
        "height": 480,
        "deviceScaleFactor": 1,
    }))["tabId"]
    cli_tab = tool_json(client.tool("tab_open", {"url": base_url + "/repl-home", "windowless": False, "select": False}))["tabId"]
    try:
        tool_json(client.tool("page_wait", {"tabId": shot_tab, "selector": "#intro"}))
        tool_json(client.tool("page_wait", {"tabId": noise_tab, "selector": "#noise-ready", "text": "READY"}))
        tool_json(client.tool("page_wait", {"tabId": cli_tab, "selector": "#intro"}))

        # 11a. Inline page_screenshot returns native MCP image block + lightweight handle, and deduplicates repeats
        shot_resp = client.repl("return await cra.page_screenshot({ tabId: args.tabId });", args={"tabId": shot_tab})
        shot_payload = repl_payload(shot_resp)
        shot_val = shot_payload["value"]
        shot_imgs = image_blocks(shot_resp)
        shot_bytes = base64.b64decode(shot_imgs[0]["data"]) if shot_imgs else b""
        dup_resp = client.repl(
            "const s = await cra.page_screenshot({ tabId: args.tabId }); return [s, s];",
            args={"tabId": shot_tab},
        )
        dup_payload = repl_payload(dup_resp)
        dup_imgs = image_blocks(dup_resp)
        dup_bytes = base64.b64decode(dup_imgs[0]["data"]) if dup_imgs else b""
        check(
            "11a: browser_repl returns native MCP image block + lightweight handle (no data) and deduplicates [shot, shot]",
            len(shot_imgs) == 1
            and shot_imgs[0].get("mimeType") == "image/jpeg"
            and is_valid_image_bytes(shot_bytes, "image/jpeg")
            and isinstance(shot_val, dict)
            and isinstance(shot_val.get("imageId"), str)
            and shot_val["imageId"].startswith("img_")
            and shot_val.get("mimeType") == "image/jpeg"
            and shot_val.get("base64Bytes") == len(shot_imgs[0]["data"])
            and "data" not in shot_val
            and not shot_payload.get("omittedImages")
            and len(dup_imgs) == 1
            and is_valid_image_bytes(dup_bytes, "image/jpeg")
            and len(dup_imgs[0]["data"]) == dup_payload["value"][0]["base64Bytes"]
            and not dup_payload.get("omittedImages"),
            {"shot_val": shot_val, "shot_img_count": len(shot_imgs), "dup_img_count": len(dup_imgs)},
        )

        # 11b. cra.replOnly compact client returning await cra.page_screenshot({ tabId }) also returns native MCP image block
        compact_shot_resp = compact_client.repl(
            """
            const { tabId } = await cra.tab_open({ url: args.url, windowless: true });
            try {
              await cra.page_wait({ tabId, selector: '#intro' });
              return await cra.page_screenshot({ tabId });
            } finally {
              await cra.tab_close({ tabId });
            }
            """,
            args={"url": base_url + "/repl-home"},
        )
        compact_shot_payload = repl_payload(compact_shot_resp)
        compact_shot_val = compact_shot_payload["value"]
        compact_shot_imgs = image_blocks(compact_shot_resp)
        compact_shot_bytes = base64.b64decode(compact_shot_imgs[0]["data"]) if compact_shot_imgs else b""
        check(
            "11b: cra.replOnly compact client returning page_screenshot handle returns valid native MCP image block",
            len(compact_shot_imgs) == 1
            and compact_shot_imgs[0].get("mimeType") == "image/jpeg"
            and is_valid_image_bytes(compact_shot_bytes, "image/jpeg")
            and isinstance(compact_shot_val, dict)
            and isinstance(compact_shot_val.get("imageId"), str)
            and compact_shot_val.get("base64Bytes") == len(compact_shot_imgs[0]["data"])
            and "data" not in compact_shot_val
            and not compact_shot_payload.get("omittedImages"),
            {"val": compact_shot_val, "img_count": len(compact_shot_imgs)},
        )

        # 11c. 5 screenshots (including 4 concurrent via Promise.all across distinct tabs) -> first 4 attached in order, 5th omitted with limit_exceeded
        concurrent_tabs = [shot_tab]
        try:
            for idx in range(3):
                opened = client.tool(
                    "tab_open",
                    {"url": f"{base_url}/catalog?page={idx + 2}", "windowless": True},
                )
                extra_tab = json.loads(opened["result"]["content"][0]["text"])["tabId"]
                concurrent_tabs.append(extra_tab)
                client.tool("page_wait", {"tabId": extra_tab, "text": "Catalog Page"})
            five_resp = client.repl(
                """
                const first = await cra.page_screenshot({ tabId: args.tabIds[0] });
                const rest = await Promise.all(
                  args.tabIds.map((tabId) => cra.page_screenshot({ tabId }))
                );
                return [first, ...rest];
                """,
                args={"tabIds": concurrent_tabs},
            )
        finally:
            for extra_tab in concurrent_tabs[1:]:
                try:
                    client.tool("tab_close", {"tabId": extra_tab})
                except Exception:
                    pass
        five_payload = repl_payload(five_resp)
        five_handles = five_payload["value"]
        five_imgs = image_blocks(five_resp)
        five_omitted = five_payload.get("omittedImages", [])
        check(
            "11c: 5 screenshots (4 concurrent Promise.all) attach first 4 in order and omit 5th with limit_exceeded",
            isinstance(five_handles, list)
            and len(five_handles) == 5
            and all("data" not in h and isinstance(h.get("imageId"), str) for h in five_handles)
            and len(five_imgs) == 4
            and all(
                is_valid_image_bytes(base64.b64decode(img["data"]), img["mimeType"])
                and len(img["data"]) == five_handles[i]["base64Bytes"]
                for i, img in enumerate(five_imgs)
            )
            and len(five_omitted) == 1
            and five_omitted[0].get("imageId") == five_handles[4]["imageId"]
            and five_omitted[0].get("reason") == "limit_exceeded",
            {"handles": five_handles, "img_count": len(five_imgs), "omitted": five_omitted},
        )

        # 11d. Over-1-MiB screenshots (4 /repl-noise PNGs) -> isError=False, fits what fits, omits rest with envelope_limit, commits state
        env_resp = client.repl(
            """
            state.afterEnvelopeOmit = 'committed';
            const shots = [];
            for (let i = 0; i < 4; i++) {
              shots.push(await cra.page_screenshot({ tabId: args.tabId, format: 'png' }));
            }
            return shots;
            """,
            args={"tabId": noise_tab},
            timeout_ms=60000,
        )
        env_payload = repl_payload(env_resp)
        env_handles = env_payload["value"]
        env_imgs = image_blocks(env_resp)
        env_omitted = env_payload.get("omittedImages", [])
        state_after_env = repl_payload(client.repl("return state.afterEnvelopeOmit;"))["value"]
        expected_omitted_ids = [h["imageId"] for h in env_handles[len(env_imgs):]]
        check(
            "11d: over-1-MiB PNG screenshots succeed with isError=False, attach fitting images, omit rest with envelope_limit, and commit state",
            isinstance(env_handles, list)
            and len(env_handles) == 4
            and 1 <= len(env_imgs) < 4
            and all(
                img.get("mimeType") == "image/png"
                and is_valid_image_bytes(base64.b64decode(img["data"]), "image/png")
                and len(img["data"]) == env_handles[i]["base64Bytes"]
                for i, img in enumerate(env_imgs)
            )
            and len(env_omitted) == 4 - len(env_imgs)
            and all(entry.get("reason") == "envelope_limit" for entry in env_omitted)
            and [entry.get("imageId") for entry in env_omitted] == expected_omitted_ids
            and state_after_env == "committed",
            {
                "sizes": [h.get("base64Bytes") for h in env_handles],
                "img_count": len(env_imgs),
                "omitted": env_omitted,
                "state_after": state_after_env,
            },
        )

        # 11e. Stale handle in state + fabricated handle (alone -> 0 images; mixed with fresh -> ONLY fresh attached)
        run1_resp = client.repl(
            "const s = await cra.page_screenshot({ tabId: args.tabId }); state.staleShot = s; return { savedId: s.imageId };",
            args={"tabId": shot_tab},
        )
        run1_payload = repl_payload(run1_resp)
        saved_id = run1_payload["value"]["savedId"]
        run1_imgs = image_blocks(run1_resp)

        stale_alone_resp = client.repl(
            "return { stale: state.staleShot, fake: { imageId: 'img_fake_1', mimeType: 'image/png' } };"
        )
        stale_alone_payload = repl_payload(stale_alone_resp)
        stale_alone_imgs = image_blocks(stale_alone_resp)
        stale_alone_omitted = stale_alone_payload.get("omittedImages", [])

        stale_mixed_resp = client.repl(
            """
            const fresh = await cra.page_screenshot({ tabId: args.tabId });
            return [state.staleShot, fresh, { imageId: 'img_fake_1', mimeType: 'image/png' }];
            """,
            args={"tabId": shot_tab},
        )
        stale_mixed_payload = repl_payload(stale_mixed_resp)
        stale_mixed_imgs = image_blocks(stale_mixed_resp)
        stale_mixed_omitted = stale_mixed_payload.get("omittedImages", [])
        fresh_handle = stale_mixed_payload["value"][1]
        fresh_bytes = base64.b64decode(stale_mixed_imgs[0]["data"]) if stale_mixed_imgs else b""
        check(
            "11e: stale handle from state + fabricated handle omitted with unknown_handle (alone -> 0 images; mixed -> only fresh attached)",
            len(run1_imgs) == 0
            and not run1_payload.get("omittedImages")
            and len(stale_alone_imgs) == 0
            and {e.get("imageId") for e in stale_alone_omitted} == {saved_id, "img_fake_1"}
            and all(e.get("reason") == "unknown_handle" for e in stale_alone_omitted)
            and len(stale_mixed_imgs) == 1
            and is_valid_image_bytes(fresh_bytes, "image/jpeg")
            and len(stale_mixed_imgs[0]["data"]) == fresh_handle["base64Bytes"]
            and {e.get("imageId") for e in stale_mixed_omitted} == {saved_id, "img_fake_1"}
            and all(e.get("reason") == "unknown_handle" for e in stale_mixed_omitted),
            {
                "saved_id": saved_id,
                "run1_imgs": len(run1_imgs),
                "alone_imgs": len(stale_alone_imgs),
                "alone_omitted": stale_alone_omitted,
                "mixed_imgs": len(stale_mixed_imgs),
                "mixed_omitted": stale_mixed_omitted,
            },
        )

        # 11f. Direct page_screenshot outside REPL and saveToFile=true inside REPL unchanged
        direct_resp = client.tool("page_screenshot", {"tabId": shot_tab})
        direct_imgs = image_blocks(direct_resp)
        direct_texts = [c["text"] for c in direct_resp["result"]["content"] if c.get("type") == "text"]
        direct_meta = json.loads(direct_texts[0]) if direct_texts else {}
        direct_bytes = base64.b64decode(direct_imgs[0]["data"]) if direct_imgs else b""

        save_resp = client.repl(
            "return await cra.page_screenshot({ tabId: args.tabId, saveToFile: true });",
            args={"tabId": shot_tab},
        )
        save_payload = repl_payload(save_resp)
        save_val = save_payload["value"]
        save_imgs = image_blocks(save_resp)
        save_path = Path(save_val["path"]) if isinstance(save_val, dict) and isinstance(save_val.get("path"), str) else None
        check(
            "11f: direct page_screenshot outside REPL and saveToFile=true inside REPL remain unchanged",
            len(direct_imgs) == 1
            and is_valid_image_bytes(direct_bytes, direct_imgs[0].get("mimeType", ""))
            and "imageId" not in direct_meta
            and isinstance(direct_meta.get("width"), int)
            and len(save_imgs) == 0
            and not save_payload.get("omittedImages")
            and "imageId" not in save_val
            and save_path is not None
            and save_path.is_file()
            and is_valid_image_bytes(save_path.read_bytes(), "image/jpeg"),
            {"direct_meta": direct_meta, "save_val": save_val, "save_imgs": len(save_imgs)},
        )

        # 11g. Cra --cli --json browser_repl returning screenshot extracts valid JPEG file in `images`
        cli_shot = subprocess.run(
            [
                str(cra.executable),
                "--cli",
                "--json",
                "browser_repl",
                f'code=return await cra.page_screenshot({{tabId: "{cli_tab}"}});',
            ],
            env=cra.cli_env(),
            capture_output=True,
            text=True,
            timeout=30,
        )
        cli_shot_payload = json.loads(cli_shot.stdout) if cli_shot.stdout.strip() else {}
        cli_images = cli_shot_payload.get("images")
        cli_img_path = Path(cli_images[0]) if isinstance(cli_images, list) and len(cli_images) == 1 else None
        cli_img_ok = bool(cli_img_path and cli_img_path.is_file() and is_valid_image_bytes(cli_img_path.read_bytes(), "image/jpeg"))
        try:
            cli_val = (cli_shot_payload.get("result") or {}).get("value") if isinstance(cli_shot_payload.get("result"), dict) else None
            check(
                "11g: Cra --cli --json browser_repl code=... extracts valid JPEG file in images and parsed result.value",
                cli_shot.returncode == 0
                and cli_shot_payload.get("ok") is True
                and isinstance(cli_val, dict)
                and isinstance(cli_val.get("imageId"), str)
                and "data" not in cli_val
                and isinstance(cli_images, list)
                and len(cli_images) == 1
                and cli_img_ok,
                {"rc": cli_shot.returncode, "out": cli_shot.stdout, "err": cli_shot.stderr},
            )
        finally:
            if cli_img_path and cli_img_path.is_file():
                cli_img_path.unlink(missing_ok=True)
    finally:
        for tid in (shot_tab, noise_tab, cli_tab):
            try:
                tool_json(client.tool("tab_close", {"tabId": tid}))
            except Exception:
                pass

    compact_client.close()
    other.close()
    client.close()
    return checks


# ---------------------------------------------------------------------------
# Benchmark Tasks (Atomic 41 Tools vs browser_repl)
# ---------------------------------------------------------------------------

def parse_catalog_items(text: str):
    items = []
    for match in re.finditer(
        r"ITEM\|(SKU-\d+)\|([a-z]+)\|(\d+\.\d{2})\|(in-stock|out-of-stock)\|([^\s|]+)",
        text,
    ):
        sku, cat, price_s, stock_s, tags = match.groups()
        items.append((sku, cat, float(price_s), stock_s == "in-stock", tags))
    return items


def run_task1_atomic(client: MCPClient, base_url: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()

    tab = tool_json(client.tool("tab_open", {"url": f"{base_url}/bench/catalog?page=1", "windowless": True}))["tabId"]
    seen = {}
    for page in range(1, 6):
        tool_json(client.tool("page_wait", {"tabId": tab, "url": f"{base_url}/bench/catalog?page={page}"}))
        doc = tool_json(client.tool("page_read", {"tabId": tab}))
        for sku, cat, price, in_stock, _tags in parse_catalog_items(doc["text"]):
            if cat == "compute" and in_stock and price >= 100.0:
                seen[sku] = price
        if page < 5:
            tool_json(client.tool("page_click", {"tabId": tab, "selector": "#next-page"}))
    tool_json(client.tool("tab_close", {"tabId": tab}))

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    skus = sorted(seen.keys())
    total_cents = sum(round(seen[s] * 100) for s in skus)
    result = {
        "count": len(skus),
        "totalPrice": round(total_cents / 100.0, 2),
        "avgPrice": round((total_cents / 100.0) / len(skus), 2),
        "skus": skus,
    }
    return {
        "result": result,
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def run_task1_page_batch(client: MCPClient, base_url: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()

    tab = tool_json(client.tool("tab_open", {"url": f"{base_url}/bench/catalog?page=1", "windowless": True}))["tabId"]
    steps = []
    for page in range(1, 6):
        steps.append({"tool": "page_wait", "arguments": {"url": f"{base_url}/bench/catalog?page={page}"}})
        steps.append({"tool": "page_read", "arguments": {}})
        if page < 5:
            steps.append({"tool": "page_click", "arguments": {"selector": "#next-page"}})
    batch_resp = client.tool("page_batch", {"tabId": tab, "steps": steps, "compact": False})
    assert not batch_resp.get("error") and not batch_resp["result"].get("isError"), batch_resp
    seen = {}
    for item in batch_resp["result"].get("content", []):
        if item.get("type") != "text":
            continue
        raw_text = item.get("text", "")
        m_hdr = re.match(r"^\d+\. page_read:\s*(\{.*\})$", raw_text, re.S)
        if not m_hdr:
            continue
        doc = json.loads(m_hdr.group(1))
        for sku, cat, price, in_stock, _tags in parse_catalog_items(doc.get("text", "")):
            if cat == "compute" and in_stock and price >= 100.0:
                seen[sku] = price
    tool_json(client.tool("tab_close", {"tabId": tab}))

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    skus = sorted(seen.keys())
    total_cents = sum(round(seen[s] * 100) for s in skus)
    result = {
        "count": len(skus),
        "totalPrice": round(total_cents / 100.0, 2),
        "avgPrice": round((total_cents / 100.0) / len(skus), 2),
        "skus": skus,
    }
    return {
        "result": result,
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def run_task1_repl(client: MCPClient, base_url: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()
    code = """
    const { tabId } = await cra.tab_open({ url: args.startUrl, windowless: true });
    try {
      const seen = new Map();
      const rx = /ITEM\\|(SKU-\\d+)\\|([a-z]+)\\|(\\d+\\.\\d{2})\\|(in-stock|out-of-stock)\\|([^\\s|]+)/g;
      for (let page = 1; page <= 5; page++) {
        await cra.page_wait({ tabId, url: args.pagePrefix + page });
        const doc = await cra.page_read({ tabId });
        for (const m of doc.text.matchAll(rx)) {
          const sku = m[1], cat = m[2], price = Number(m[3]), inStock = m[4] === 'in-stock';
          if (cat === 'compute' && inStock && price >= 100) {
            seen.set(sku, price);
          }
        }
        if (page < 5) {
          await cra.page_click({ tabId, selector: '#next-page' });
        }
      }
      const skus = [...seen.keys()].sort();
      const totalCents = skus.reduce((acc, s) => acc + Math.round(seen.get(s) * 100), 0);
      return {
        count: skus.length,
        totalPrice: Math.round(totalCents) / 100,
        avgPrice: Math.round(((totalCents / 100) / skus.length) * 100) / 100,
        skus
      };
    } finally {
      await cra.tab_close({ tabId });
    }
    """
    payload = repl_payload(
        client.repl(
            code,
            args={"startUrl": f"{base_url}/bench/catalog?page=1", "pagePrefix": f"{base_url}/bench/catalog?page="},
            timeout_ms=45000,
        )
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return {
        "result": payload["value"],
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def run_task2_atomic(client: MCPClient, base_url: str, run_id: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()

    tab = tool_json(client.tool("tab_open", {
        "url": f"{base_url}/bench/orders?run={run_id}",
        "windowless": True,
        "captureNetwork": True,
    }))["tabId"]

    confirmed_order_id = None
    filtered_requests = []
    for attempt in range(1, 5):
        tool_json(client.tool("page_wait", {"tabId": tab, "selector": "#order-status", "text": f"attempt={attempt}"}))
        net = tool_json(client.tool("page_network", {"tabId": tab, "urlFilter": "/api/orders"}))
        filtered_requests = net["requests"]
        # Verify urlFilter excluded static/telemetry noise
        assert all("/api/orders" in r["url"] for r in filtered_requests), filtered_requests
        has_200 = any(str(r.get("status")) == "200" for r in filtered_requests)
        if has_200:
            doc = tool_json(client.tool("page_read", {"tabId": tab}))
            m = re.search(r"CONFIRMED\|([A-Z0-9-]+)\|(\d+)\|attempt=(\d+)", doc["text"])
            assert m, doc["text"]
            confirmed_order_id = m.group(1)
            break
        tool_json(client.tool("page_click", {"tabId": tab, "selector": "#retry-orders"}))

    tool_json(client.tool("tab_close", {"tabId": tab}))
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    statuses = [int(r["status"]) if str(r.get("status", "")).isdigit() else r.get("status") for r in filtered_requests]
    return {
        "result": {
            "orderId": confirmed_order_id,
            "filteredCount": len(filtered_requests),
            "statuses": statuses,
            "noiseExcluded": all("/api/orders" in r["url"] for r in filtered_requests),
        },
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def run_task2_repl(client: MCPClient, base_url: str, run_id: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()
    code = """
    const { tabId } = await cra.tab_open({ url: args.url, windowless: true, captureNetwork: true });
    try {
      let filtered = [];
      let orderId = null;
      for (let attempt = 1; attempt <= 4; attempt++) {
        await cra.page_wait({ tabId, selector: '#order-status', text: 'attempt=' + attempt });
        const net = await cra.page_network({ tabId, urlFilter: '/api/orders' });
        filtered = net.requests || [];
        if (filtered.some(r => Number(r.status) === 200)) {
          const doc = await cra.page_read({ tabId });
          const m = doc.text.match(/CONFIRMED\\|([A-Z0-9-]+)\\|(\\d+)\\|attempt=(\\d+)/);
          if (!m) throw new Error('missing confirmation: ' + doc.text);
          orderId = m[1];
          break;
        }
        await cra.page_click({ tabId, selector: '#retry-orders' });
      }
      return {
        orderId,
        filteredCount: filtered.length,
        statuses: filtered.map(r => Number(r.status)),
        noiseExcluded: filtered.every(r => r.url.includes('/api/orders'))
      };
    } finally {
      await cra.tab_close({ tabId });
    }
    """
    payload = repl_payload(client.repl(code, args={"url": f"{base_url}/bench/orders?run={run_id}"}, timeout_ms=45000))
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return {
        "result": payload["value"],
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def run_task3_atomic(client: MCPClient, base_url: str, run_id: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()

    tab_a = tool_json(client.tool("tab_open", {"url": f"{base_url}/bench/pricing", "windowless": True}))["tabId"]
    tab_b = tool_json(client.tool("tab_open", {"url": f"{base_url}/bench/audit?run={run_id}", "windowless": True}))["tabId"]

    tool_json(client.tool("page_wait", {"tabId": tab_a, "selector": "#pricing"}))
    tool_json(client.tool("page_wait", {"tabId": tab_b, "selector": "#audit-table"}))
    doc_a = tool_json(client.tool("page_read", {"tabId": tab_a}))
    doc_b = tool_json(client.tool("page_read", {"tabId": tab_b}))

    prices = {m.group(1): round(float(m.group(2)) * 100) for m in re.finditer(r"PRICE\|(SKU-[A-Z0-9]+)\|(\d+\.\d{2})", doc_a["text"])}
    audits = {m.group(1): round(float(m.group(2)) * 100) for m in re.finditer(r"AUDIT\|(SKU-[A-Z0-9]+)\|(\d+\.\d{2})", doc_b["text"])}
    mismatches = sorted(sku for sku, p in prices.items() if audits.get(sku) != p)
    delta_cents = sum(prices[sku] - audits[sku] for sku in mismatches)
    delta_str = f"{delta_cents / 100.0:.2f}"

    tool_json(client.tool("page_fill", {"tabId": tab_b, "selector": "#mismatch-skus", "text": ",".join(mismatches)}))
    tool_json(client.tool("page_fill", {"tabId": tab_b, "selector": "#delta-total", "text": delta_str}))
    tool_json(client.tool("page_click", {"tabId": tab_b, "selector": "#submit-audit"}))

    tool_json(client.tool("page_wait", {"tabId": tab_b, "selector": "#audit-result", "text": "AUDIT_ACCEPTED"}))
    confirm_doc = tool_json(client.tool("page_read", {"tabId": tab_b}))
    m = re.search(r"AUDIT_ACCEPTED:\d+:\d+\.\d{2}", confirm_doc["text"])
    assert m, confirm_doc["text"]
    confirmation = m.group(0)
    tool_json(client.tool("tab_close", {"tabId": tab_a}))
    tool_json(client.tool("tab_close", {"tabId": tab_b}))

    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return {
        "result": {"mismatches": mismatches, "deltaTotal": delta_str, "confirmation": confirmation},
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def run_task3_repl(client: MCPClient, base_url: str, run_id: str):
    calls_before = client.tool_calls
    bytes_before = client.response_bytes
    t0 = time.perf_counter()
    code = """
    const [a, b] = await Promise.all([
      cra.tab_open({ url: args.baseUrl + '/bench/pricing', windowless: true }),
      cra.tab_open({ url: args.baseUrl + '/bench/audit?run=' + encodeURIComponent(args.runId), windowless: true })
    ]);
    try {
      await Promise.all([
        cra.page_wait({ tabId: a.tabId, selector: '#pricing' }),
        cra.page_wait({ tabId: b.tabId, selector: '#audit-table' })
      ]);
      const [docA, docB] = await Promise.all([
        cra.page_read({ tabId: a.tabId }),
        cra.page_read({ tabId: b.tabId })
      ]);
      const prices = {};
      for (const m of docA.text.matchAll(/PRICE\\|(SKU-[A-Z0-9]+)\\|(\\d+\\.\\d{2})/g)) {
        prices[m[1]] = Math.round(Number(m[2]) * 100);
      }
      const audits = {};
      for (const m of docB.text.matchAll(/AUDIT\\|(SKU-[A-Z0-9]+)\\|(\\d+\\.\\d{2})/g)) {
        audits[m[1]] = Math.round(Number(m[2]) * 100);
      }
      const mismatches = Object.keys(prices).filter(k => audits[k] !== prices[k]).sort();
      const deltaCents = mismatches.reduce((acc, k) => acc + (prices[k] - audits[k]), 0);
      const deltaTotal = (deltaCents / 100).toFixed(2);
      await cra.page_fill({ tabId: b.tabId, selector: '#mismatch-skus', text: mismatches.join(',') });
      await cra.page_fill({ tabId: b.tabId, selector: '#delta-total', text: deltaTotal });
      await cra.page_click({ tabId: b.tabId, selector: '#submit-audit' });
      await cra.page_wait({ tabId: b.tabId, selector: '#audit-result', text: 'AUDIT_ACCEPTED' });
      const confirmDoc = await cra.page_read({ tabId: b.tabId });
      const cm = confirmDoc.text.match(/AUDIT_ACCEPTED:\\d+:\\d+\\.\\d{2}/);
      if (!cm) throw new Error('missing confirmation: ' + confirmDoc.text);
      return { mismatches, deltaTotal, confirmation: cm[0] };
    } finally {
      await Promise.allSettled([
        cra.tab_close({ tabId: a.tabId }),
        cra.tab_close({ tabId: b.tabId })
      ]);
    }
    """
    payload = repl_payload(client.repl(code, args={"baseUrl": base_url, "runId": run_id}, timeout_ms=45000))
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    return {
        "result": payload["value"],
        "mcp_round_trips": client.tool_calls - calls_before,
        "response_wire_bytes": client.response_bytes - bytes_before,
        "wall_ms": round(elapsed_ms, 1),
    }


def measure_binary_sizes(app: Path, baseline_app: Path | None):
    def bundle_bins(root: Path):
        with (root / "Contents/Info.plist").open("rb") as f:
            info = plistlib.load(f)
        main_bin = root / "Contents/MacOS" / info["CFBundleExecutable"]
        plugin_candidates = [
            root / "Contents/MacOS/CraPluginHost",
            root / "Contents/Helpers/CraPluginHost",
        ]
        plugin_bin = next((p for p in plugin_candidates if p.exists()), None)
        return {
            "app_executable": str(main_bin),
            "app_bytes": main_bin.stat().st_size if main_bin.exists() else None,
            "plugin_host": str(plugin_bin) if plugin_bin else None,
            "plugin_host_bytes": plugin_bin.stat().st_size if plugin_bin else None,
        }

    current = bundle_bins(app)
    out = {"current": current, "baseline": None, "delta": None}
    if baseline_app and baseline_app.exists():
        base = bundle_bins(baseline_app)
        out["baseline"] = base
        out["delta"] = {
            "app_bytes": (
                current["app_bytes"] - base["app_bytes"]
                if current["app_bytes"] is not None and base["app_bytes"] is not None
                else None
            ),
            "plugin_host_bytes": (
                current["plugin_host_bytes"] - base["plugin_host_bytes"]
                if current["plugin_host_bytes"] is not None and base["plugin_host_bytes"] is not None
                else None
            ),
        }
    return out


def run_benchmarks(cra: CraInstance, base_url: str, station: StationState, baseline_app: Path | None, default_handshake: tuple[int, int]):
    # 1. Measure real handshake tools/list wire bytes across all three modes from real Cra MCP connections:
    #    - default 37-tool (scripts off, history off, repl off — measured from default-config Cra launch)
    #    - standard 42-tool (with history + scripts + repl on)
    #    - compact 1-tool (cra.replOnly: {})
    default_count, default_bytes = default_handshake

    full_client = cra.connect(name="bench-full")
    full_list, full_bytes = full_client.call_raw("tools/list")
    full_count = len(full_list["result"]["tools"])

    compact_client = cra.connect(name="bench-compact", experimental={"cra.replOnly": {}})
    compact_list, compact_bytes = compact_client.call_raw("tools/list")
    compact_count = len(compact_list["result"]["tools"])
    assert compact_count == 1 and compact_list["result"]["tools"][0]["name"] == "browser_repl", compact_list

    handshake = {
        "full_enabled": {
            "tool_count": full_count,
            "wire_bytes_measured": full_bytes,
            "estimated_tokens_bytes_div_4": round(full_bytes / 4.0, 1),
        },
        "default_37_tools": {
            "tool_count": default_count,
            "wire_bytes_measured": default_bytes,
            "estimated_tokens_bytes_div_4": round(default_bytes / 4.0, 1),
        },
        "compact_repl_mode": {
            "tool_count": compact_count,
            "wire_bytes_measured": compact_bytes,
            "estimated_tokens_bytes_div_4": round(compact_bytes / 4.0, 1),
            "reduction_vs_full_pct": round((1.0 - compact_bytes / full_bytes) * 100.0, 2),
            "reduction_vs_default_pct": round((1.0 - compact_bytes / default_bytes) * 100.0, 2),
        },
    }

    # Warm up BOTH clients (tabs_list + trivial REPL) and record standalone trivial REPL spawn/exit latency.
    _ = tool_json(full_client.tool("tabs_list"))
    t_warm = time.perf_counter()
    assert repl_payload(compact_client.repl("return 1;", timeout_ms=10000))["value"] == 1
    trivial_repl_warmup_ms = round((time.perf_counter() - t_warm) * 1000.0, 1)
    t_triv = time.perf_counter()
    assert repl_payload(compact_client.repl("return 2;", timeout_ms=10000))["value"] == 2
    trivial_repl_wall_ms = round((time.perf_counter() - t_triv) * 1000.0, 1)

    # Task 1: Multi-page pagination + conditional filtering + deduplicated aggregation
    t1_expected = expected_task1_summary()
    t1_atomic = run_task1_atomic(full_client, base_url)
    t1_batch = run_task1_page_batch(full_client, base_url)
    t1_repl = run_task1_repl(compact_client, base_url)
    assert t1_atomic["result"] == t1_expected, (t1_atomic["result"], t1_expected)
    assert t1_batch["result"] == t1_expected, (t1_batch["result"], t1_expected)
    assert t1_repl["result"] == t1_expected, (t1_repl["result"], t1_expected)

    # Task 2: page_network(urlFilter=...) API inspection + transient failure retry
    t2_atomic = run_task2_atomic(full_client, base_url, run_id="atomic-t2")
    t2_repl = run_task2_repl(compact_client, base_url, run_id="repl-t2")
    expected_t2 = {
        "orderId": "ORD-2026-9941",
        "filteredCount": 3,
        "statuses": [503, 503, 200],
        "noiseExcluded": True,
    }
    assert t2_atomic["result"] == expected_t2, (t2_atomic["result"], expected_t2)
    assert t2_repl["result"] == expected_t2, (t2_repl["result"], expected_t2)

    # Task 3: Dual-tab cross-comparison + form write-back
    t3_expected = expected_task3_reconciliation()
    t3_atomic = run_task3_atomic(full_client, base_url, run_id="atomic-t3")
    t3_repl = run_task3_repl(compact_client, base_url, run_id="repl-t3")
    for label, res, rid in [("atomic", t3_atomic, "atomic-t3"), ("repl", t3_repl, "repl-t3")]:
        assert res["result"]["mismatches"] == t3_expected["mismatches"], (label, res)
        assert res["result"]["deltaTotal"] == t3_expected["deltaTotal"], (label, res)
        assert res["result"]["confirmation"].startswith("AUDIT_ACCEPTED:"), (label, res)
        assert station.audit_submissions.get(rid, {}).get("ok") is True, (label, station.audit_submissions)

    full_client.close()
    compact_client.close()

    binary = measure_binary_sizes(cra.app, baseline_app)

    tasks = [
        {"name": "Task 1: 5-page pagination + filter + dedup", "atomic": t1_atomic, "page_batch": t1_batch, "repl": t1_repl},
        {"name": "Task 2: page_network(urlFilter) + 503 retry", "atomic": t2_atomic, "repl": t2_repl},
        {"name": "Task 3: Dual-tab cross-compare + form write-back", "atomic": t3_atomic, "repl": t3_repl},
    ]
    report = {
        "methodology": {
            "measured_fields": [
                "wire_bytes_measured",
                "mcp_round_trips",
                "response_wire_bytes",
                "wall_ms (single-run local measurement)",
                "trivial_repl_wall_ms",
                "binary.current.*_bytes",
                "binary.delta.*_bytes",
            ],
            "estimated_or_derived_fields": [
                "estimated_tokens_bytes_div_4 (bytes / 4 heuristic)",
            ],
            "environment": "Local Python HTTP server + isolated Cra.app (zero external network); both atomic and REPL clients warmed before tasks",
        },
        "handshake": handshake,
        "trivial_repl_startup": {
            "warmup_ms": trivial_repl_warmup_ms,
            "second_call_ms": trivial_repl_wall_ms,
        },
        "tasks": tasks,
        "binary": binary,
    }
    return report


def format_markdown_report(report: dict) -> str:
    h = report["handshake"]
    lines = [
        "### Handshake `tools/list` Wire Size (Measured vs Estimated Tokens)",
        "",
        "| Mode | Tool Count | Wire Bytes (Measured) | Est. Tokens (`bytes/4`, Estimated) | Reduction |",
        "| --- | ---: | ---: | ---: | ---: |",
        f"| Full enabled | {h['full_enabled']['tool_count']} | {h['full_enabled']['wire_bytes_measured']:,} B | ~{h['full_enabled']['estimated_tokens_bytes_div_4']:,.0f} | baseline |",
        f"| Default (all optional gates off) | {h['default_37_tools']['tool_count']} | {h['default_37_tools']['wire_bytes_measured']:,} B | ~{h['default_37_tools']['estimated_tokens_bytes_div_4']:,.0f} | — |",
        f"| Compact (`cra.replOnly: {{}}`) | {h['compact_repl_mode']['tool_count']} | {h['compact_repl_mode']['wire_bytes_measured']:,} B | ~{h['compact_repl_mode']['estimated_tokens_bytes_div_4']:,.0f} | -{h['compact_repl_mode']['reduction_vs_full_pct']:.1f}% vs full / -{h['compact_repl_mode']['reduction_vs_default_pct']:.1f}% vs default |",
        "",
        "### End-to-End Multi-Step Benchmarks (Real Chromium + `MCPServer`, Single-Run Local HTTP Station)",
        "",
        "| Task | Mode | MCP Round-Trips (Measured) | Cumulative JSON Response Bytes (Measured) | Local Wall Time ms (Single-Run) |",
        "| --- | --- | ---: | ---: | ---: |",
    ]
    for task in report["tasks"]:
        a = task["atomic"]
        r = task["repl"]
        lines.append(f"| {task['name']} | Atomic tools | {a['mcp_round_trips']} | {a['response_wire_bytes']:,} B | {a['wall_ms']:.1f} |")
        if "page_batch" in task:
            pb = task["page_batch"]
            lines.append(f"| {task['name']} | `page_batch` (14 steps) | {pb['mcp_round_trips']} | {pb['response_wire_bytes']:,} B | {pb['wall_ms']:.1f} |")
        lines.append(f"| {task['name']} | `browser_repl` | {r['mcp_round_trips']} | {r['response_wire_bytes']:,} B | {r['wall_ms']:.1f} |")

    b = report["binary"]
    cur = b["current"]
    delta = b["delta"]
    lines += [
        "",
        "### Binary Size (Measured)",
        "",
        "| Binary | Current Size | Baseline Delta |",
        "| --- | ---: | ---: |",
    ]
    app_sz = f"{cur['app_bytes']:,} B ({cur['app_bytes'] / 1024:.1f} KB)" if cur["app_bytes"] is not None else "N/A"
    ph_sz = f"{cur['plugin_host_bytes']:,} B ({cur['plugin_host_bytes'] / 1024:.1f} KB)" if cur["plugin_host_bytes"] is not None else "N/A"
    if delta:
        app_d = f"{delta['app_bytes']:+,} B ({delta['app_bytes'] / 1024:+.1f} KB)" if delta["app_bytes"] is not None else "N/A"
        ph_d = f"{delta['plugin_host_bytes']:+,} B ({delta['plugin_host_bytes'] / 1024:+.1f} KB)" if delta["plugin_host_bytes"] is not None else "N/A"
    else:
        app_d = "N/A (pass --baseline-app)"
        ph_d = "N/A (pass --baseline-app)"
    lines.append(f"| `Cra` executable | {app_sz} | {app_d} |")
    lines.append(f"| `CraPluginHost` executable | {ph_sz} | {ph_d} |")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Real-app MCP browser_repl regression & A/B benchmark suite.")
    parser.add_argument("--app", default="build/CraDev.app", help="Path to built Cra.app or CraDev.app")
    parser.add_argument("--benchmark", action="store_true", help="Run the 3 A/B benchmarks and print JSON + Markdown report")
    parser.add_argument("--all", action="store_true", help="Run both regression suite and A/B benchmarks")
    parser.add_argument("--baseline-app", default=None, help="Optional baseline .app bundle for binary size delta")
    parser.add_argument("--output", default=None, help="Optional path to write JSON benchmark report")
    opts = parser.parse_args()

    station = StationState()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), make_handler(station))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base_url = f"http://127.0.0.1:{server.server_port}"

    cra = CraInstance(Path(opts.app))
    try:
        run_reg = opts.all or not opts.benchmark
        run_bench = opts.all or opts.benchmark

        if run_reg:
            cra.launch(allows_repl=True, allows_scripts=True, allows_history=False)
            checks = run_regressions(cra, base_url, station)
            print(f"\nALL {len(checks)} browser_repl regression checks PASSED.", flush=True)
            cra.quit()

        if run_bench:
            # First measure real default 37-tool tools/list on a fresh mcp.json with all optional gates off.
            mcp_json = cra.profile / "mcp.json"
            if mcp_json.exists():
                mcp_json.unlink()
            cra.launch(allows_repl=False, allows_scripts=False, allows_history=False)
            default_client = cra.connect(name="bench-default")
            default_list, default_bytes = default_client.call_raw("tools/list")
            default_count = len(default_list["result"]["tools"])
            assert default_count == 37, f"Expected 37 default tools, got {default_count}"
            default_client.close()
            cra.quit()

            # Then launch with history + scripts + repl enabled for 42-tool full vs compact + tasks.
            cra.launch(allows_repl=True, allows_scripts=True, allows_history=True)
            baseline = Path(opts.baseline_app).resolve() if opts.baseline_app else None
            report = run_benchmarks(cra, base_url, station, baseline, (default_count, default_bytes))
            print("\n=== BENCHMARK JSON ===", flush=True)
            print(json.dumps(report, indent=2), flush=True)
            print("\n=== BENCHMARK MARKDOWN ===", flush=True)
            print(format_markdown_report(report), flush=True)
            if opts.output:
                Path(opts.output).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    except Exception:
        print(f"DIAGNOSTICS {cra.folder}", file=sys.stderr, flush=True)
        if cra.log_path.exists():
            tail = cra.log_path.read_text(errors="replace").splitlines()[-40:]
            print("--- browser.log tail ---\n" + "\n".join(tail), file=sys.stderr, flush=True)
        raise
    finally:
        cra.cleanup()
        server.shutdown()


if __name__ == "__main__":
    main()
