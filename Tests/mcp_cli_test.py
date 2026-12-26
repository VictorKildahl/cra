"""`Cra --cli` against a local Unix peer, without Chromium: one MCP session per command (MCPCommandLine)."""
import base64
import json
import os
import pathlib
import socket
import subprocess
import sys
import tempfile
import threading
import time

binary = sys.argv[1]
PNG = b"\x89PNG\r\n\x1a\nfake"

with tempfile.TemporaryDirectory(prefix="cra-mcp-cli-", dir="/tmp") as folder:
    path = str(pathlib.Path(folder) / "socket")
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(path)
    listener.listen()
    seen = []
    asked = {"tab_show": 0}

    def answer(request):
        method = request.get("method")
        if method == "initialize":
            return {"protocolVersion": request["params"]["protocolVersion"], "capabilities": {"tools": {}}, "serverInfo": {"name": "cra", "version": "1"}}
        if method == "tools/list":
            return {"tools": [{
                "name": "tabs_list",
                "description": "List the user's tabs. More.",
                "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
                "annotations": {"readOnlyHint": True, "destructiveHint": False, "openWorldHint": False},
            }]}
        if method == "_cra/sessions":
            return {"content": [{"type": "text", "text": json.dumps({"sessions": [{"session": "research", "state": "kept", "connections": 0}]})}], "isError": False}
        if method == "_cra/close":
            return {"content": [{"type": "text", "text": json.dumps({"closed": request["params"]["session"]})}], "isError": False}
        if method == "_cra/keepalive":
            return {"content": [{"type": "text", "text": json.dumps({"session": request["params"]["session"], "state": "kept", "graceSeconds": int(request["params"]["seconds"])})}], "isError": False}
        name, arguments = request["params"]["name"], request["params"]["arguments"]
        if name == "page_screenshot":
            return {"content": [{"type": "image", "mimeType": "image/png", "data": base64.b64encode(PNG).decode()},
                                {"type": "text", "text": "{\"width\":1}"}], "isError": False}
        if name == "tabs_list":
            return {"content": [{"type": "text", "text": "Cra is asking the user to allow Cra CLI. Wait for their answer, then try again."}], "isError": True, "_meta": {"cra/asking": True}}
        if name == "tab_show":
            # The user answers after two tries.
            asked["tab_show"] += 1
            if asked["tab_show"] <= 2:
                return {"content": [{"type": "text", "text": "Cra is asking the user to allow Cra CLI. Wait for their answer, then try again."}], "isError": True, "_meta": {"cra/asking": True}}
            return {"content": [{"type": "text", "text": "{\"status\":\"shown\"}"}], "isError": False}
        if name == "page_console":
            # A page's error that reads like Cra asking: not marked, so cra doesn't repeat the call.
            asked["page_console"] = asked.get("page_console", 0) + 1
            return {"content": [{"type": "text", "text": "Cra is asking the user to allow Cra CLI. (thrown by the page)"}], "isError": True}
        if name == "page_dialog":
            # A page's own words, with escape sequences, in an error and in a result.
            return {"content": [{"type": "text", "text": "A JavaScript alert is open (\"boom \u001b[2J\u009b31m\")."}], "isError": True}
        if name == "page_read":
            return {"content": [{"type": "text", "text": "{\"title\": \"evil\u009b31m\", \"text\": \"line one\\nline two\"}"}], "isError": False}
        if name == "page_click":
            return {
                "content": [{"type": "text", "text": json.dumps({"status": "clicked"})}],
                "isError": False,
                "structuredContent": {
                    "input": {"code": "ok", "dispatched": True},
                    "blocker": {"kind": "cookie", "summary": "Cookie banner"},
                },
            }
        if name == "page_press":
            return {
                "content": [{"type": "text", "text": "Condition not met."}],
                "isError": True,
                "structuredContent": {
                    "blocker": {"kind": "login", "summary": "Sign in required"},
                    "wait": {"unmet": [{"kind": "text", "expected": "Done"}]},
                    "input": {"code": "blocked"},
                },
            }
        if name == "page_drag":
            # What Cra answers when the call runs out of time (MCPProtocol.timeoutReply).
            return {"content": [{"type": "text", "text": "Request timed out after 120 s."}], "isError": True,
                    "structuredContent": {"error": {"code": "timed_out"}}}
        if name == "page_batch":
            return {
                "content": [{"type": "text", "text": "Batch stopped at step 1."}],
                "isError": True,
                "structuredContent": {
                    "steps": [{
                        "step": 1,
                        "tool": "page_click",
                        "status": "failed",
                        "structuredContent": {"blocker": {"kind": "captcha"}},
                    }],
                },
            }
        if name == "page_network":
            return {
                "content": [
                    {"type": "text", "text": json.dumps({"requests": [{"url": "https://example.com"}]})},
                    {"type": "text", "text": "Header override rules changed."},
                ],
                "isError": False,
                "structuredContent": {"notices": ["Header override rules changed."]},
            }
        if name == "tab_close":
            return {
                "content": [
                    {"type": "text", "text": "Tab could not be closed."},
                    {"type": "text", "text": "Header override rules cleared."},
                ],
                "isError": True,
                "structuredContent": {
                    "blocker": {"kind": "permission"},
                    "notices": ["Header override rules cleared."],
                },
            }
        return {"content": [{"type": "text", "text": json.dumps({"tool": name, "arguments": arguments}, sort_keys=True)}], "isError": False}

    def serve():
        while True:
            try:
                peer, _ = listener.accept()
            except OSError:
                return
            with peer, peer.makefile("rb") as reader:
                session = []
                for line in reader:
                    request = json.loads(line)
                    session.append(request)
                    tool = (request.get("params") or {}).get("name")
                    if tool == "page_wait":     # Cra never answers; hold until the client times out and closes
                        peer.settimeout(3)
                        try:
                            peer.recv(1)
                        except OSError:
                            pass
                        break
                    if tool == "page_hover":    # Cra goes away after the call went out
                        break
                    if "id" in request:
                        try:
                            peer.sendall(json.dumps({"jsonrpc": "2.0", "id": request["id"], "result": answer(request)}).encode() + b"\n")
                        except (BrokenPipeError, ConnectionResetError):
                            break
                    if request.get("id") == 2:
                        break
                seen.append(session)

    threading.Thread(target=serve, daemon=True).start()

    def cli(*words):
        return subprocess.run([binary, "--cli-at", path, *words], capture_output=True, timeout=15, text=True)

    # A call: typed arguments in, the tool's text out, exit 0.
    opened = cli("tab_open", "url=https://example.com/?a=b", "select=true")
    assert opened.returncode == 0, opened.stderr
    assert json.loads(opened.stdout) == {"tool": "tab_open", "arguments": {"url": "https://example.com/?a=b", "select": True}}, opened.stdout
    session = seen[-1]
    assert [m.get("method") for m in session] == ["initialize", "notifications/initialized", "tools/call"], session
    assert session[0]["params"]["clientInfo"]["name"] == "Cra CLI"
    # Every command names its session, so Cra keeps it for the next (MCPSessionKeeper); "" is the agent's own.
    assert session[0]["params"]["_meta"] == {"craSession": ""}, session[0]
    named = cli("--session", "research", "tab_open", "url=https://example.com")
    assert named.returncode == 0 and seen[-1][0]["params"]["_meta"] == {"craSession": "research"}, named
    from_env = subprocess.run([binary, "--cli-at", path, "tabs_search", "query=x"], capture_output=True, timeout=15, text=True,
                              env=dict(os.environ, CRA_SESSION="env-session"))
    assert from_env.returncode == 0 and seen[-1][0]["params"]["_meta"] == {"craSession": "env-session"}, from_env

    # --json: one object on stdout, the tool's JSON text parsed.
    as_json = cli("--json", "tab_open", "url=https://example.com")
    assert as_json.returncode == 0 and json.loads(as_json.stdout) == {"ok": True, "result": {"tool": "tab_open", "arguments": {"url": "https://example.com"}}}, as_json.stdout

    # structuredContent is preserved in --json on both success and failure, and surfaced in plain text on failure.
    click_json = cli("--json", "page_click", "tabId=S", "ref=e1")
    click_payload = json.loads(click_json.stdout)
    assert click_json.returncode == 0 and click_payload["ok"] is True and click_payload["result"] == {"status": "clicked"}, click_json
    assert click_payload["structuredContent"] == {
        "input": {"code": "ok", "dispatched": True},
        "blocker": {"kind": "cookie", "summary": "Cookie banner"},
    }, click_payload

    press_json = cli("--json", "page_press", "tabId=F", "key=Enter")
    press_payload = json.loads(press_json.stdout)
    assert press_json.returncode == 1 and press_payload["ok"] is False and press_payload["code"] == "failed" and press_payload["error"] == "Condition not met.", press_json
    assert press_payload["structuredContent"] == {
        "blocker": {"kind": "login", "summary": "Sign in required"},
        "wait": {"unmet": [{"kind": "text", "expected": "Done"}]},
        "input": {"code": "blocked"},
    }, press_payload

    press_plain = cli("page_press", "tabId=F", "key=Enter")
    assert press_plain.returncode == 1 and not press_plain.stdout, press_plain
    assert "Condition not met." in press_plain.stderr and "blocker:" in press_plain.stderr and "Sign in required" in press_plain.stderr, press_plain.stderr
    assert "wait.unmet:" in press_plain.stderr and "Done" in press_plain.stderr and "input:" not in press_plain.stderr, press_plain.stderr

    # Cra's own timeout is a failure: exit 1, the words on stderr, the code in --json.
    drag = ("page_drag", "tabId=F", "selector=#a", "targetSelector=#b")
    late = cli(*drag)
    assert late.returncode == 1 and not late.stdout and "timed out after 120 s" in late.stderr, late
    late_json = cli("--json", *drag)
    assert late_json.returncode == 1 and json.loads(late_json.stdout) == {
        "ok": False, "code": "failed", "error": "Request timed out after 120 s.",
        "structuredContent": {"error": {"code": "timed_out"}}}, late_json

    batch_args = json.dumps({"tabId": "B", "steps": [{"tool": "page_click", "arguments": {"ref": "e1"}}]})
    batch_json = cli("--json", "page_batch", batch_args)
    batch_payload = json.loads(batch_json.stdout)
    assert batch_json.returncode == 1 and batch_payload["ok"] is False and batch_payload["structuredContent"]["steps"][0]["structuredContent"]["blocker"]["kind"] == "captcha", batch_json
    batch_plain = cli("page_batch", batch_args)
    assert batch_plain.returncode == 1 and "step 1 (page_click) failed" in batch_plain.stderr and "captcha" in batch_plain.stderr, batch_plain

    # Trailing notices attached via structuredContent.notices keep --json result parsed as a JSON object while
    # surfacing notices in structuredContent.notices (and keeping plain-text output intact).
    net_json = cli("--json", "page_network", "tabId=N")
    net_payload = json.loads(net_json.stdout)
    assert net_json.returncode == 0 and net_payload["ok"] is True, net_json
    assert net_payload["result"] == {"requests": [{"url": "https://example.com"}]}, net_payload
    assert net_payload["structuredContent"] == {"notices": ["Header override rules changed."]}, net_payload
    net_plain = cli("page_network", "tabId=N")
    assert net_plain.returncode == 0 and "https://example.com" in net_plain.stdout and "Header override rules changed." in net_plain.stdout, net_plain

    close_json = cli("--json", "tab_close", "tabId=N")
    close_payload = json.loads(close_json.stdout)
    assert close_json.returncode == 1 and close_payload["ok"] is False and close_payload["code"] == "failed", close_json
    assert close_payload["error"] == "Tab could not be closed.", close_payload
    assert close_payload["structuredContent"] == {"blocker": {"kind": "permission"}, "notices": ["Header override rules cleared."]}, close_payload
    close_plain = cli("tab_close", "tabId=N")
    assert close_plain.returncode == 1 and not close_plain.stdout, close_plain
    assert "Tab could not be closed." in close_plain.stderr and "blocker:" in close_plain.stderr, close_plain.stderr
    assert close_plain.stderr.count("Header override rules cleared.") == 1, close_plain.stderr

    # An image goes to a private file of its own; its path is printed.
    shot = cli("page_screenshot", "tabId=T")
    assert shot.returncode == 0, shot.stderr
    first, second = shot.stdout.splitlines()
    assert first.startswith("Image saved to ") and first.endswith(".png"), shot.stdout
    image = first.removeprefix("Image saved to ")
    assert pathlib.Path(image).read_bytes() == PNG and oct(os.stat(image).st_mode & 0o777) == "0o600"
    os.remove(image)
    assert json.loads(second) == {"width": 1}

    # While Cra asks the user, the command waits and asks again; it tells once on stderr.
    started = time.monotonic()
    shown = cli("tab_show", "tabId=A")
    assert shown.returncode == 0 and json.loads(shown.stdout) == {"status": "shown"}, shown
    assert shown.stderr.count("Waiting for the user to allow Cra CLI in Cra") == 1 and 1.5 < time.monotonic() - started < 10, shown

    # Words alone don't make cra wait: a page could throw them to have a call repeated.
    lookalike = cli("page_console", "tabId=A")
    assert lookalike.returncode == 1 and asked["page_console"] == 1 and "Waiting" not in lookalike.stderr, (lookalike, asked)

    # A failed call (waiting for the user's Allow, with --no-wait) exits 1 with the reason on stderr.
    asked = cli("--no-wait", "tabs_list")
    assert asked.returncode == 1 and not asked.stdout and "asking the user" in asked.stderr, asked
    asked_json = cli("--json", "--no-wait", "tabs_list")
    reply = json.loads(asked_json.stdout)
    assert asked_json.returncode == 1 and reply["ok"] is False and reply["code"] == "failed" and "asking the user" in reply["error"], asked_json

    # Page text can't drive the terminal: control characters print as \u00NN, in errors and results; --json keeps
    # the text but escapes C1 too.
    dialog = cli("page_dialog", "tabId=A", "action=accept")
    assert dialog.returncode == 1 and "\x1b" not in dialog.stderr and "\x9b" not in dialog.stderr and "boom \\u001b[2J\\u009b31m" in dialog.stderr, dialog
    page = cli("page_read", "tabId=A")
    assert "\x9b" not in page.stdout and "\\u009b31m" in page.stdout, page
    page_json = cli("--json", "page_read", "tabId=A")
    assert "\x9b" not in page_json.stdout and json.loads(page_json.stdout)["result"]["title"] == "evil\x9b31m", page_json

    # Arguments from stdin.
    piped = subprocess.run([binary, "--cli-at", path, "page_fill", "-"], input='{"tabId": "A", "text": "two\\nlines"}', capture_output=True, timeout=15, text=True)
    assert piped.returncode == 0 and json.loads(piped.stdout)["arguments"] == {"tabId": "A", "text": "two\nlines"}, piped

    # Padded/formatted single-arg JSON parses cleanly instead of falling through to name=value.
    padded_json = cli("tabs_search", "\r\n\t {\n  \"query\": \"a=b\",\n  \"limit\": 3\n} \r\n")
    assert padded_json.returncode == 0 and json.loads(padded_json.stdout)["arguments"] == {"query": "a=b", "limit": 3}, padded_json
    padded_bad_json = cli("tabs_search", "  {not json")
    assert padded_bad_json.returncode == 2 and padded_bad_json.stderr == "The arguments aren't a JSON object.\n", padded_bad_json

    # Stdin empty, whitespace-only, invalid UTF-8, and bounded size limit (> 1 MiB fails fast without draining).
    LIMIT = 1_048_576
    empty_stdin = subprocess.run([binary, "--cli-at", path, "page_read", "-"], input=b"", capture_output=True, timeout=15)
    assert empty_stdin.returncode == 2 and b"No arguments on stdin." in empty_stdin.stderr, empty_stdin
    ws_stdin = subprocess.run([binary, "--cli-at", path, "page_read", "-"], input=b"  \t\r\n  ", capture_output=True, timeout=15)
    assert ws_stdin.returncode == 2 and b"No arguments on stdin." in ws_stdin.stderr, ws_stdin

    bad_utf8 = subprocess.run([binary, "--cli-at", path, "page_read", "-"], input=b"\xff\xfe", capture_output=True, timeout=15)
    assert bad_utf8.returncode == 2 and b"valid UTF-8" in bad_utf8.stderr and b"No arguments on stdin" not in bad_utf8.stderr, bad_utf8

    over_ws = subprocess.run([binary, "--cli-at", path, "page_read", "-"], input=b" " * (LIMIT + 1), capture_output=True, timeout=15)
    assert over_ws.returncode == 2 and b"over 1 MB" in over_ws.stderr and b"No arguments on stdin" not in over_ws.stderr, over_ws

    over_utf8 = subprocess.run([binary, "--cli-at", path, "page_read", "-"], input=b"\xff" * (LIMIT + 1), capture_output=True, timeout=15)
    assert over_utf8.returncode == 2 and b"over 1 MB" in over_utf8.stderr and b"valid UTF-8" not in over_utf8.stderr, over_utf8

    over_json = subprocess.run([binary, "--cli-at", path, "--json", "page_read", "-"], input=b" " * (LIMIT + 1), capture_output=True, timeout=15)
    over_payload = json.loads(over_json.stdout.decode())
    assert over_json.returncode == 2 and over_payload["ok"] is False and over_payload["code"] == "usage" and "over 1 MB" in over_payload["error"], over_json

    exact_ws_plus_json = b" " * (LIMIT - len(b'{"query":"ok"}')) + b'{"query":"ok"}'
    assert len(exact_ws_plus_json) == LIMIT
    exact_ok = subprocess.run([binary, "--cli-at", path, "tabs_search", "-"], input=exact_ws_plus_json, capture_output=True, timeout=15)
    assert exact_ok.returncode == 0 and json.loads(exact_ok.stdout.decode())["arguments"] == {"query": "ok"}, exact_ok

    # Streaming > 1 MiB into a pipe stops early (writer sees BrokenPipeError well before 8 MiB).
    proc = subprocess.Popen([binary, "--cli-at", path, "page_fill", "-"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    chunk = b"a" * 65536
    written = 0
    saw_broken_pipe = False
    try:
        while written < 8 * LIMIT:
            proc.stdin.write(chunk)
            written += len(chunk)
    except BrokenPipeError:
        saw_broken_pipe = True
    finally:
        try:
            proc.stdin.close()
        except BrokenPipeError:
            pass
    _, err_bytes = proc.communicate(timeout=15)
    assert proc.returncode == 2 and b"over 1 MB" in err_bytes, (proc.returncode, err_bytes)
    assert saw_broken_pipe and written < 8 * LIMIT, (saw_broken_pipe, written)

    # A Cra that doesn't answer: --timeout ends the command, and the tool may have run. Well before cli()'s 15 s cap,
    # with room for starting the binary under the thread sanitizer, which took it past 2.5 s on the Nightly (9 Dec 2026).
    started = time.monotonic()
    slow = cli("--timeout", "1", "page_wait", "tabId=A")
    assert slow.returncode == 1 and "didn't answer within 1 s" in slow.stderr and time.monotonic() - started < 8, slow
    subsec = cli("--timeout", "0.5", "page_wait", "tabId=A")
    assert subsec.returncode == 1 and "didn't answer within 0.5 s" in subsec.stderr, subsec
    # A Cra that closes the connection after the call: the tool may have run, so not "unreachable".
    dropped = cli("page_hover", "tabId=A", "x=1", "y=1")
    assert dropped.returncode == 1 and "may or may not have run" in dropped.stderr, dropped

    # tools: the running Cra's own list.
    tools = cli("tools")
    assert tools.returncode == 0 and tools.stdout == "tabs_list\n    List the user's tabs.\n", tools.stdout
    assert seen[-1][-1]["method"] == "tools/list"
    tools_json = cli("--json", "tools")
    assert json.loads(tools_json.stdout)["result"] == [{"name": "tabs_list", "description": "List the user's tabs. More."}], tools_json.stdout
    tools_schema = cli("tools", "--schema")
    assert tools_schema.returncode == 0 and "\n" in tools_schema.stdout, tools_schema
    schema_list = json.loads(tools_schema.stdout)
    assert len(schema_list) == 1 and schema_list[0]["name"] == "tabs_list", schema_list
    assert schema_list[0]["inputSchema"]["type"] == "object" and schema_list[0]["annotations"]["readOnlyHint"] is True, schema_list
    assert seen[-1][-1]["method"] == "tools/list"
    tools_schema_json = cli("--json", "tools", "--schema")
    assert tools_schema_json.returncode == 0, tools_schema_json
    schema_envelope = json.loads(tools_schema_json.stdout)
    assert schema_envelope["ok"] is True and schema_envelope["result"] == schema_list, schema_envelope

    kept = cli("--keep", "120", "tools")
    assert kept.returncode == 0 and seen[-1][0]["params"]["_meta"].get("craSessionKeep") == 120, seen[-1]
    env_kept = subprocess.run([binary, "--cli-at", path, "tools"], capture_output=True, timeout=15, text=True,
                              env=dict(os.environ, CRA_SESSION_KEEP="300"))
    assert env_kept.returncode == 0 and seen[-1][0]["params"]["_meta"].get("craSessionKeep") == 300, seen[-1]

    listed = cli("--json", "sessions")
    assert listed.returncode == 0 and json.loads(listed.stdout)["result"]["sessions"][0]["session"] == "research", listed.stdout
    assert seen[-1][-1]["method"] == "_cra/sessions", seen[-1]
    kept_ctrl = cli("--json", "keepalive", "research", "120")
    assert kept_ctrl.returncode == 0 and json.loads(kept_ctrl.stdout)["result"]["graceSeconds"] == 120, kept_ctrl.stdout
    assert seen[-1][-1]["method"] == "_cra/keepalive", seen[-1]
    closed = cli("--json", "close", "research")
    assert closed.returncode == 0 and json.loads(closed.stdout)["result"]["closed"] == "research", closed.stdout
    assert seen[-1][-1]["method"] == "_cra/close", seen[-1]

    # Mistakes, help, the skill and install never connect.
    sessions = len(seen)
    wrong = cli("page_read")
    assert wrong.returncode == 2 and wrong.stderr.startswith("page_read needs tabId."), wrong
    typo = cli("tab_opne", "url=https://example.com")
    assert typo.returncode == 2 and "Did you mean tab_open?" in typo.stderr, typo
    typo_json = cli("--json", "page_read", "tabid=A")
    assert typo_json.returncode == 2 and json.loads(typo_json.stdout)["code"] == "usage" and "Did you mean tabId?" in json.loads(typo_json.stdout)["error"], typo_json
    assert cli("--session", "../x", "tools").returncode == 2
    assert cli("page_read", "tabId=A", "tabId=B").stderr == "tabId is given twice.\n"
    assert cli("--timeout", "0", "tools").returncode == 2
    assert cli("--keep", "-1", "tools").returncode == 2
    version = cli("--version")
    assert version.returncode == 0 and version.stdout.startswith("cra "), version
    version_extra = cli("--version", "extra")
    assert version_extra.returncode == 2 and not version_extra.stdout and version_extra.stderr, version_extra
    for bad_json_args in (["--json", "--bad"], ["--json", "tools", "extra"], ["--json", "tools", "--schema", "extra"], ["--json", "--schema", "tools"], ["--json", "--version", "extra"], ["--json", "--session"]):
        bad_json = cli(*bad_json_args)
        bad_payload = json.loads(bad_json.stdout)
        assert bad_json.returncode == 2 and not bad_json.stderr and bad_payload["ok"] is False and bad_payload["code"] == "usage" and bad_payload["error"], (bad_json_args, bad_json)
    assert cli("help", "page_read").stdout.startswith("cra page_read")
    assert "Usage: cra" in cli().stdout
    skill = cli("skill")
    assert skill.returncode == 0 and skill.stdout.startswith("---\nname: cra\n") and "cra tab_open url=" in skill.stdout, skill.stdout[:200]
    schema_out = cli("schema", "page_click")
    assert schema_out.returncode == 0 and json.loads(schema_out.stdout)["name"] == "page_click", schema_out
    schema_json = cli("--json", "schema", "page_click")
    assert schema_json.returncode == 0 and json.loads(schema_json.stdout)["result"]["inputSchema"]["type"] == "object", schema_json
    assert cli("schema", "no_such_tool").returncode == 2
    home = pathlib.Path(folder) / "home"
    (home / ".claude").mkdir(parents=True)
    env = dict(os.environ, CRA_AGENT_CONFIG_HOME=str(home), PATH="/usr/bin:/bin")
    installed = subprocess.run([binary, "--cli-at", path, "install"], capture_output=True, timeout=15, text=True, env=env)
    assert installed.returncode == 0, installed
    assert "~/.local/bin/cra" in installed.stdout and "the skill for Claude Code" in installed.stdout and "add ~/.local/bin to your PATH" in installed.stdout, installed.stdout
    script = home / ".local/bin/cra"
    assert oct(script.stat().st_mode & 0o777) == "0o755" and f"exec '{binary}' --cli \"$@\"" in script.read_text(), script.read_text()
    assert (home / ".claude/skills/cra/SKILL.md").read_text() == skill.stdout.removesuffix("\n")
    # Through the installed command.
    via = subprocess.run([str(script), "--cli-at", path, "help", "tab_open"], capture_output=True, timeout=15, text=True)
    assert via.returncode == 0 and via.stdout.startswith("cra tab_open"), via
    # Someone else's cra stays.
    script.write_text("#!/bin/sh\necho mine\n")
    refused = subprocess.run([binary, "--cli-at", path, "install"], capture_output=True, timeout=15, text=True, env=env)
    assert refused.returncode == 1 and "is another program, so Cra left it" in refused.stderr and script.read_text() == "#!/bin/sh\necho mine\n", refused
    assert len(seen) == sessions
    listener.close()

    # No Cra: says how to turn it on, exit 3 (not 1: the tool didn't fail, nothing ran).
    off = subprocess.run([binary, "--cli-at", path + "-missing", "tabs_list"], capture_output=True, timeout=5, text=True)
    assert off.returncode == 3 and not off.stdout and "Allow local agents to control Cra" in off.stderr, off
    off_json = subprocess.run([binary, "--cli-at", path + "-missing", "--json", "tabs_list"], capture_output=True, timeout=5, text=True)
    assert off_json.returncode == 3 and json.loads(off_json.stdout)["code"] == "unreachable", off_json

    # Passive doctor --mcp: never connects to a fake listener, distinguishes missing/bad paths/permissions,
    # rejects invalid arguments, and never prints paths.
    doc_dir = pathlib.Path(folder) / "doctor"
    doc_dir.mkdir(mode=0o700)
    fake_sock_path = str(doc_dir / "mcp.sock")
    fake_listener = socket.socket(socket.AF_UNIX)
    fake_listener.bind(fake_sock_path)
    os.chmod(fake_sock_path, 0o600)
    fake_listener.listen(1)
    fake_listener.setblocking(False)
    try:
        doc_ok = subprocess.run([binary, "--cli-at", fake_sock_path, "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
        assert doc_ok.returncode == 0 and "preflight_passed" in doc_ok.stdout and not doc_ok.stderr, doc_ok
        assert folder not in doc_ok.stdout and "reachable" not in doc_ok.stdout.lower(), doc_ok.stdout
        doc_json = subprocess.run([binary, "--cli-at", fake_sock_path, "--json", "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
        payload = json.loads(doc_json.stdout)
        assert doc_json.returncode == 0 and payload["ok"] is True and payload["result"]["status"] == "preflight_passed", doc_json
        assert payload["result"]["passiveOnly"] is True and "live_connection" in payload["result"]["notChecked"], payload
        assert folder not in doc_json.stdout and "reachable" not in payload["result"], payload
        # Broad socket permissions fail passive preflight.
        os.chmod(fake_sock_path, 0o644)
        doc_broad_sock = subprocess.run([binary, "--cli-at", fake_sock_path, "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
        doc_broad_sock_json = subprocess.run([binary, "--cli-at", fake_sock_path, "--json", "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
        os.chmod(fake_sock_path, 0o600)
        assert doc_broad_sock.returncode == 3 and "permission_denied" in doc_broad_sock.stderr and folder not in doc_broad_sock.stderr, doc_broad_sock
        broad_payload = json.loads(doc_broad_sock_json.stdout)
        assert doc_broad_sock_json.returncode == 3 and broad_payload["ok"] is False and broad_payload["code"] == "unreachable" and broad_payload["error"], doc_broad_sock_json
        assert broad_payload["structuredContent"]["status"] == "permission_denied" and broad_payload["structuredContent"]["passiveOnly"] is True, broad_payload
        assert broad_payload["structuredContent"]["summary"] and broad_payload["structuredContent"]["next"] and "live_connection" in broad_payload["structuredContent"]["notChecked"], broad_payload
        assert folder not in doc_broad_sock_json.stdout, doc_broad_sock_json.stdout
        # Unsafe lock file fails passive preflight without touching it.
        fake_lock_path = doc_dir / "mcp.sock.lock"
        os.symlink("/tmp/other.lock", fake_lock_path)
        doc_bad_lock = subprocess.run([binary, "--cli-at", fake_sock_path, "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
        doc_bad_lock_json = subprocess.run([binary, "--cli-at", fake_sock_path, "--json", "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
        assert doc_bad_lock.returncode == 3 and "permission_denied" in doc_bad_lock.stderr and "lock file" in doc_bad_lock.stderr and os.path.islink(fake_lock_path), doc_bad_lock
        lock_payload = json.loads(doc_bad_lock_json.stdout)
        assert doc_bad_lock_json.returncode == 3 and lock_payload["ok"] is False and lock_payload["code"] == "unreachable" and lock_payload["error"], doc_bad_lock_json
        assert lock_payload["structuredContent"]["status"] == "permission_denied" and "lock file" in lock_payload["structuredContent"]["summary"], lock_payload
        assert lock_payload["structuredContent"]["next"] and lock_payload["structuredContent"]["passiveOnly"] is True and "live_connection" in lock_payload["structuredContent"]["notChecked"], lock_payload
        assert folder not in doc_bad_lock_json.stdout and os.path.islink(fake_lock_path), doc_bad_lock_json
        os.unlink(fake_lock_path)
        # Non-blocking accept proves doctor made zero socket connections.
        try:
            conn, _ = fake_listener.accept()
            conn.close()
            raise AssertionError("doctor connected to the listening socket")
        except BlockingIOError:
            pass
    finally:
        fake_listener.close()
        os.unlink(fake_sock_path)

    doc_missing = subprocess.run([binary, "--cli-at", fake_sock_path, "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
    assert doc_missing.returncode == 3 and not doc_missing.stdout and "no_socket" in doc_missing.stderr and folder not in doc_missing.stderr, doc_missing
    doc_missing_json = subprocess.run([binary, "--cli-at", fake_sock_path, "--json", "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
    miss_payload = json.loads(doc_missing_json.stdout)
    assert doc_missing_json.returncode == 3 and miss_payload["ok"] is False and miss_payload["code"] == "unreachable" and "no_socket" in miss_payload["error"], doc_missing_json
    assert miss_payload["structuredContent"]["status"] == "no_socket" and miss_payload["structuredContent"]["passiveOnly"] is True, miss_payload
    assert miss_payload["structuredContent"]["summary"] and miss_payload["structuredContent"]["next"] and "live_connection" in miss_payload["structuredContent"]["notChecked"], miss_payload
    assert folder not in doc_missing_json.stdout, doc_missing_json.stdout

    # Direct file/URL opening (`cra <file-or-url>` and `cra open <file-or-url>`) bypasses the MCP socket completely.
    html_file = pathlib.Path(folder) / "calibration_dashboard.html"
    html_file.write_text("<h1>dashboard</h1>")
    open_log = pathlib.Path(folder) / "opened.txt"
    seen_before_open = len(seen)
    open_env = {**os.environ, "CRA_TEST_OPEN_LOG": str(open_log), "CRA_SESSION": "bad name", "CRA_SESSION_KEEP": "bad", "CRA_COMPACT": "1"}

    direct_file = subprocess.run([binary, "--cli-at", path, str(html_file)], env=open_env, capture_output=True, timeout=5, text=True)
    assert direct_file.returncode == 0 and direct_file.stdout == "" and direct_file.stderr == "", direct_file
    assert open_log.read_text().splitlines() == [html_file.as_uri()], open_log.read_text()

    relative_file = subprocess.run([binary, "--cli-at", path, "./calibration_dashboard.html"], cwd=folder, env=open_env, capture_output=True, timeout=5, text=True)
    assert relative_file.returncode == 0 and relative_file.stdout == "" and relative_file.stderr == "", relative_file
    assert open_log.read_text().splitlines() in ([html_file.as_uri()], [html_file.resolve().as_uri()]), open_log.read_text()

    direct_multi_json = subprocess.run(
        [binary, "--cli-at", path, "--json", "open", str(html_file), "https://example.com/report"],
        env=open_env, capture_output=True, timeout=5, text=True,
    )
    assert direct_multi_json.returncode == 0 and direct_multi_json.stderr == "", direct_multi_json
    opened_payload = json.loads(direct_multi_json.stdout)
    expected_urls = [html_file.as_uri(), "https://example.com/report"]
    assert opened_payload == {"ok": True, "result": {"opened": expected_urls}}, opened_payload
    assert open_log.read_text().splitlines() == expected_urls, open_log.read_text()

    missing_path = str(pathlib.Path(folder) / "missing.html")
    missing_res = subprocess.run([binary, "--cli-at", path, missing_path], env=open_env, capture_output=True, timeout=5, text=True)
    assert missing_res.returncode == 2 and not missing_res.stdout and f"File not found: {missing_path}" in missing_res.stderr, missing_res

    bad_flag_res = subprocess.run([binary, "--cli-at", path, "--session", "work", str(html_file)], env=open_env, capture_output=True, timeout=5, text=True)
    assert bad_flag_res.returncode == 2 and "apply to MCP commands" in bad_flag_res.stderr, bad_flag_res

    # Without an app bundle (standalone test binary without CRA_TEST_OPEN_LOG), open fails cleanly with exit 3.
    no_bundle = subprocess.run([binary, "--cli-at", path, str(html_file)], capture_output=True, timeout=5, text=True)
    assert no_bundle.returncode == 3 and "app bundle" in no_bundle.stderr, no_bundle

    # None of the open calls touched the MCP socket.
    assert len(seen) == seen_before_open, seen[seen_before_open:]


    (doc_dir / "mcp.sock").write_text("not a socket")
    doc_file = subprocess.run([binary, "--cli-at", fake_sock_path, "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
    assert doc_file.returncode == 3 and "invalid_endpoint" in doc_file.stderr and (doc_dir / "mcp.sock").read_text() == "not a socket", doc_file
    os.unlink(fake_sock_path)

    doc_long = subprocess.run([binary, "--cli-at", "/tmp/" + "a" * 110 + "/mcp.sock", "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
    assert doc_long.returncode == 3 and "path_too_long" in doc_long.stderr and "aaaaaaaaaa" not in doc_long.stderr, doc_long

    os.chmod(doc_dir, 0o777)
    doc_perm = subprocess.run([binary, "--cli-at", fake_sock_path, "doctor", "--mcp"], capture_output=True, timeout=5, text=True)
    os.chmod(doc_dir, 0o700)
    assert doc_perm.returncode == 3 and "permission_denied" in doc_perm.stderr, doc_perm

    for bad_args in (["doctor"], ["doctor", "--bad"], ["doctor", "--mcp", "extra"], ["--json", "doctor"]):
        bad = subprocess.run([binary, "--cli-at", fake_sock_path, *bad_args], capture_output=True, timeout=5, text=True)
        assert bad.returncode == 2, (bad_args, bad)
print("MCP CLI: approval wait, control characters, stdin, timeout, dropped call, typed call, sessions, --json, image to a private file, failure on stderr, tools, mistakes with suggestions, skill, install, Cra off, doctor --mcp")
