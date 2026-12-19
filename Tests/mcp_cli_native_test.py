#!/usr/bin/env python3
"""Contract tests for the native C CraCLI binary against a mock Unix MCP socket and sibling Cra stub."""
import base64
import json
import os
from pathlib import Path
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import threading

cli_bin = sys.argv[1]


def run_cli(sock_path, *args, env=None, stdin_text=None, timeout=10):
    merged = os.environ.copy()
    merged.pop("CRA_SESSION", None)
    merged.pop("CRA_SESSION_KEEP", None)
    if env:
        merged.update(env)
    return subprocess.run(
        [cli_bin, "--cli-at", sock_path, *args],
        input=stdin_text,
        capture_output=True,
        text=True,
        timeout=timeout,
        env=merged,
    )


with tempfile.TemporaryDirectory(prefix="cra-cli-native-", dir="/tmp") as folder:
    sock_path = os.path.join(folder, "mcp.sock")
    state = {
        "inits": [],
        "calls": [],
        "approvals_left": 0,
        "hang_next": False,
        "drop_next": False,
    }
    stop = threading.Event()
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(sock_path)
    os.chmod(sock_path, 0o600)
    server.listen(16)
    server.settimeout(0.1)

    def handle(conn):
        with conn:
            conn.settimeout(2.0)
            buf = b""
            while True:
                try:
                    chunk = conn.recv(65536)
                except socket.timeout:
                    break
                if not chunk:
                    break
                buf += chunk
                while b"\n" in buf:
                    raw, buf = buf.split(b"\n", 1)
                    if not raw:
                        continue
                    msg = json.loads(raw.decode("utf-8"))
                    method = msg.get("method")
                    req_id = msg.get("id")
                    if method == "initialize":
                        state["inits"].append(msg.get("params", {}))
                        reply = {
                            "jsonrpc": "2.0",
                            "id": req_id,
                            "result": {
                                "protocolVersion": "2025-11-25",
                                "capabilities": {"tools": {}},
                                "serverInfo": {"name": "Cra", "version": "0.0.0-test"},
                            },
                        }
                        conn.sendall((json.dumps(reply) + "\n").encode("utf-8"))
                    elif method == "notifications/initialized":
                        continue
                    elif state["drop_next"]:
                        state["drop_next"] = False
                        return
                    elif state["hang_next"]:
                        state["hang_next"] = False
                        stop.wait(1.5)
                        return
                    elif method == "tools/list":
                        reply = {
                            "jsonrpc": "2.0",
                            "id": req_id,
                            "result": {
                                "tools": [
                                    {"name": "tabs_list", "description": "List open tabs. Extra detail."},
                                    {"name": "page_read", "description": "Read the page text."},
                                ]
                            },
                        }
                        conn.sendall((json.dumps(reply) + "\n").encode("utf-8"))
                    elif method in ("_cra/sessions", "_cra/close", "_cra/keepalive"):
                        state["calls"].append((method, msg.get("params", {})))
                        payload = json.dumps({"method": method, "params": msg.get("params", {})})
                        reply = {
                            "jsonrpc": "2.0",
                            "id": req_id,
                            "result": {"content": [{"type": "text", "text": payload}], "isError": False},
                        }
                        conn.sendall((json.dumps(reply) + "\n").encode("utf-8"))
                    elif method == "tools/call":
                        params = msg.get("params", {})
                        name = params.get("name")
                        args = params.get("arguments", {})
                        state["calls"].append((name, args))
                        if state["approvals_left"] > 0:
                            state["approvals_left"] -= 1
                            res = {
                                "content": [{"type": "text", "text": "Waiting for approval."}],
                                "isError": True,
                                "_meta": {"cra/asking": True},
                            }
                        elif name == "tab_open":
                            res = {
                                "content": [
                                    {"type": "text", "text": json.dumps({"url": args.get("url", ""), "ok": True})},
                                    {"type": "text", "text": "Header override active."},
                                ],
                                "isError": False,
                                "structuredContent": {"notices": ["Header override active."]},
                            }
                        elif name == "page_screenshot":
                            png = b"\x89PNG\r\n\x1a\nfake"
                            res = {
                                "content": [
                                    {"type": "image", "mimeType": "image/png", "data": base64.b64encode(png).decode("ascii")},
                                    {"type": "text", "text": json.dumps({"width": 800})},
                                ],
                                "isError": False,
                            }
                        elif name == "page_click":
                            res = {
                                "content": [
                                    {"type": "text", "text": "Blocked by login."},
                                    {"type": "text", "text": "Header override cleared."},
                                ],
                                "isError": True,
                                "structuredContent": {
                                    "blocker": {"kind": "login"},
                                    "notices": ["Header override cleared."],
                                },
                            }
                        elif name == "page_read":
                            # Control char (BEL), C1 control char (U+0085), surrogate emoji, and URL slash.
                            res = {
                                "content": [{"type": "text", "text": "hi\x07\u0085🦊 https://example.com/a/b"}],
                                "isError": False,
                            }
                        else:
                            res = {
                                "content": [{"type": "text", "text": json.dumps({"tool": name, "args": args})}],
                                "isError": False,
                            }
                        conn.sendall((json.dumps({"jsonrpc": "2.0", "id": req_id, "result": res}) + "\n").encode("utf-8"))

    def serve():
        while not stop.is_set():
            try:
                conn, _ = server.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            threading.Thread(target=handle, args=(conn,), daemon=True).start()

    thread = threading.Thread(target=serve, daemon=True)
    thread.start()
    try:
        # 1. Local info commands need no socket.
        ver = run_cli(sock_path + "-unused", "--version")
        assert ver.returncode == 0 and ver.stdout.startswith("cra "), ver

        hlp = run_cli(sock_path + "-unused", "--help")
        assert hlp.returncode == 0 and "cra <tool>" in hlp.stdout, hlp

        tool_help = run_cli(sock_path + "-unused", "help", "tab_open")
        assert tool_help.returncode == 0 and "url=<string>" in tool_help.stdout, tool_help

        # 2. Unknown tool suggests the nearest valid tool.
        typo = run_cli(sock_path, "tab_opn")
        assert typo.returncode == 2 and "tab_open" in typo.stderr, typo

        bad_keep = run_cli(sock_path, "tools", env={"CRA_SESSION_KEEP": "nope"})
        assert bad_keep.returncode == 2 and "CRA_SESSION_KEEP" in bad_keep.stderr, bad_keep

        # 3. Tools listing (plain + JSON) and session control methods.
        tools_plain = run_cli(sock_path, "tools")
        assert tools_plain.returncode == 0 and "tabs_list\n    List open tabs." in tools_plain.stdout, tools_plain
        tools_json = run_cli(sock_path, "--json", "tools")
        tj = json.loads(tools_json.stdout)
        assert tools_json.returncode == 0 and tj["ok"] is True and len(tj["result"]) == 2, tj

        sess = run_cli(sock_path, "--json", "--session", "s1", "--keep", "30", "sessions")
        assert sess.returncode == 0 and json.loads(sess.stdout)["ok"] is True, sess
        assert state["inits"][-1].get("_meta", {}).get("craSession") == "s1", state["inits"][-1]
        assert state["inits"][-1].get("_meta", {}).get("craSessionKeep") == 30, state["inits"][-1]

        ka = run_cli(sock_path, "--json", "keepalive", "s1", "45")
        assert ka.returncode == 0 and state["calls"][-1] == ("_cra/keepalive", {"session": "s1", "seconds": 45}), ka
        cl = run_cli(sock_path, "--json", "close", "s1")
        assert cl.returncode == 0 and state["calls"][-1] == ("_cra/close", {"session": "s1"}), cl

        # 4. Typed arguments, local schema validation, stdin JSON, unescaped slashes, and trailing notices contract.
        bad_arg = run_cli(sock_path, "--json", "tab_open", "url=https://example.com/a/b", "background=true")
        assert bad_arg.returncode == 2 and json.loads(bad_arg.stdout)["code"] == "usage", bad_arg

        opened_json = run_cli(sock_path, "--json", "tab_open", "url=https://example.com/a/b", "windowless=true")
        op = json.loads(opened_json.stdout)
        assert opened_json.returncode == 0 and op["ok"] is True, op
        assert op["result"] == {"ok": True, "url": "https://example.com/a/b"}, op
        assert op["structuredContent"] == {"notices": ["Header override active."]}, op
        assert "https://example.com/a/b" in opened_json.stdout, opened_json.stdout

        opened_plain = run_cli(sock_path, "tab_open", "url=https://example.com/a/b")
        assert opened_plain.returncode == 0 and "Header override active." in opened_plain.stdout, opened_plain

        piped = run_cli(sock_path, "--json", "page_fill", "-", stdin_text='{"tabId":"T1","text":"line1\\nline2"}')
        pp = json.loads(piped.stdout)
        assert piped.returncode == 0 and pp["result"]["args"] == {"tabId": "T1", "text": "line1\nline2"}, pp

        # 5. Failure diagnostics + trailing notices in --json vs plain text.
        fail_json = run_cli(sock_path, "--json", "page_click", "tabId=T1", "ref=e-1")
        fj = json.loads(fail_json.stdout)
        assert fail_json.returncode == 1 and fj["ok"] is False and fj["error"] == "Blocked by login.", fj
        assert fj["structuredContent"] == {"blocker": {"kind": "login"}, "notices": ["Header override cleared."]}, fj

        fail_plain = run_cli(sock_path, "page_click", "tabId=T1", "ref=e-1")
        assert fail_plain.returncode == 1 and "Blocked by login." in fail_plain.stderr, fail_plain
        assert "blocker:" in fail_plain.stderr and fail_plain.stderr.count("Header override cleared.") == 1, fail_plain

        # 6. Private 0600 image output.
        shot = run_cli(sock_path, "--json", "page_screenshot", "tabId=T1")
        sj = json.loads(shot.stdout)
        assert shot.returncode == 0 and sj["ok"] is True and len(sj["images"]) == 1, sj
        img_path = sj["images"][0]
        try:
            mode = stat.S_IMODE(os.stat(img_path).st_mode)
            assert mode == 0o600, oct(mode)
            assert Path(img_path).read_bytes() == b"\x89PNG\r\n\x1a\nfake"
        finally:
            os.unlink(img_path)

        # 7. Control-char & C1 escaping with UTF-8/emoji preserved.
        rd = run_cli(sock_path, "page_read", "tabId=T1")
        assert rd.returncode == 0 and "\\u0007\\u0085🦊 https://example.com/a/b" in rd.stdout, rd

        # 8. Approval wait (--no-wait exits 1 immediately; waiting retries and succeeds).
        state["approvals_left"] = 1
        nowait = run_cli(sock_path, "--no-wait", "tabs_list")
        assert nowait.returncode == 1 and "Waiting for approval." in nowait.stderr, nowait

        state["approvals_left"] = 1
        waited = run_cli(sock_path, "tabs_list")
        assert waited.returncode == 0 and "Waiting for the user to allow Cra CLI" in waited.stderr, waited

        # 9. Timeout and dropped connection.
        state["hang_next"] = True
        timed_out = run_cli(sock_path, "--timeout", "0.2", "tabs_list")
        assert timed_out.returncode == 1 and "didn't answer within" in timed_out.stderr, timed_out

        state["drop_next"] = True
        dropped = run_cli(sock_path, "tabs_list")
        assert dropped.returncode == 1 and "closed the connection before answering" in dropped.stderr, dropped

        # 10. Cold-command delegation to sibling Cra binary (including when invoked via symlink).
        stub_dir = Path(folder) / "bundle"
        stub_dir.mkdir()
        cli_copy = stub_dir / "CraCLI"
        shutil.copy2(cli_bin, cli_copy)
        cli_link = Path(folder) / "cra"
        os.symlink(cli_copy, cli_link)
        cra_stub = stub_dir / "Cra"
        cra_stub.write_text("#!/bin/sh\nprintf 'DELEGATED:%s\\n' \"$*\"\n")
        cra_stub.chmod(0o755)
        for cold in (["skill"], ["schema"], ["doctor", "--mcp"], ["install"]):
            res = subprocess.run([str(cli_link), *cold], capture_output=True, text=True, timeout=5)
            assert res.returncode == 0 and res.stdout.strip() == f"DELEGATED:--cli {' '.join(cold)}", (cold, res)
    finally:
        stop.set()
        server.close()
        thread.join(timeout=2)

print("MCP native CraCLI: JSON parser, protocol, notices, 0600 images, escaping, approval wait, timeout, and cold delegation passed")
