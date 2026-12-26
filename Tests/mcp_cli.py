#!/usr/bin/env python3
"""Real-app `cra` (Cra --cli) suite: each command is its own connection, run through a shell as an agent's Bash tool
runs it. Uses a temporary profile and a local HTTP fixture only.

    python3 Tests/mcp_cli.py --app build/Cra.app

Checks the approval (asked once, for the program above the shell), that commands one after another share their
session (windowless pages and split panes stay theirs: MCPSessionKeeper), that --session keeps work apart, that a
kept session ends after its grace (-mcpSessionGrace here), that the pill names the agent running the command, and
the exit statuses.
"""
import argparse
import http.server
import json
import os
import pathlib
import plistlib
import shlex
import shutil
import socket
import subprocess
import tempfile
import threading
import time

parser = argparse.ArgumentParser()
parser.add_argument("--app", default="build/Cra.app")
options = parser.parse_args()
app = pathlib.Path(options.app).resolve()
with (app / "Contents/Info.plist").open("rb") as file:
    info = plistlib.load(file)
exe = str(app / "Contents/MacOS" / info["CFBundleExecutable"])
info_bundle_id = info["CFBundleIdentifier"]
folder = pathlib.Path(tempfile.mkdtemp(prefix="cra-mcp-cli-", dir="/tmp"))
profile = folder / "data"
profile.mkdir()
(profile / "settings.json").write_text(json.dumps({"hasSeenImportPrompt": True, "toolbarDefaultMigrated": True}))
commands = folder / "commands"
commands.touch()
log_path = folder / "browser.log"
log = log_path.open("ab")
GRACE = 4


class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = (b"<html><head><title>CLI fixture</title></head><body><h1>Hello from the fixture</h1>"
                b"<button onclick=\"document.title='clicked'\">Press</button></body></html>")
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
threading.Thread(target=server.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{server.server_port}/"
# A home whose cra is installed from an older place: Cra brings its own files up to date at launch and leaves the rest.
home = folder / "home"
(home / ".local/bin").mkdir(parents=True)
# Legacy scriptMarker (MCPCommandLineInstall.legacyScriptMarkers): Cra upgrades it to the current marker and executable at launch.
(home / ".local/bin/cra").write_text("#!/bin/sh\n# Written by Cra (Settings ▸ Agents ▸ Command line). Cra rewrites this file.\nexec '/Volumes/Old/Cra.app/Contents/MacOS/Cra' --cli \"$@\"\n")
(home / ".claude/skills/cra").mkdir(parents=True)
(home / ".claude/skills/cra/SKILL.md").write_text("---\nname: cra\n---\n<!-- Written by Cra. old version -->\n")
(home / ".cursor/skills/cra").mkdir(parents=True)
(home / ".cursor/skills/cra/SKILL.md").write_text("---\nname: cra\n---\nsomeone else's skill\n")
env = dict(os.environ, CRA_DATA_DIR=str(profile), CRA_COMMAND_FILE=str(commands), CRA_TEST_BACKGROUND="1", CRA_AGENT_CONFIG_HOME=str(home))
env.pop("CRA_SESSION", None)
process = subprocess.Popen([exe, "-mcpEnabled", "YES", "-mcpSessionGrace", str(GRACE)], env=env, stdout=log, stderr=log)
checks = []


def check(name, condition, detail=""):
    assert condition, f"{name}: {detail}"
    checks.append(name)
    print("PASS " + name, flush=True)


def eventually(predicate, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            result = predicate()
            if result:
                return result
        except Exception:
            pass
        time.sleep(.3)
    return None


def cli(*words, argv0=None):
    """`cra …` through a shell, as an agent's Bash tool runs it; argv0 names the program above the shell."""
    line = " ".join([shlex.quote(exe), "--cli"] + [shlex.quote(w) for w in words])
    if argv0:
        # "; true": zsh runs a -c line's last command in place of itself, which would take the renamed shell away.
        line = f"exec -a {argv0} /bin/zsh -c {shlex.quote(line + '; true')}"
    return subprocess.run(["/bin/zsh", "-c", line], env=env, capture_output=True, text=True, timeout=60)


def value(result):
    assert result.returncode == 0, result
    return json.loads(result.stdout)


def debug(command):
    with commands.open("a") as f:
        f.write(command + "\n")


try:
    def listening():
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(str(profile / "mcp.sock"))
            return True
    check("Cra listens", eventually(listening, 90))
    check("an installed cra from an older place runs this Cra after launch",
          eventually(lambda: f"exec '{exe}' --cli" in (home / ".local/bin/cra").read_text()
                     and "# Written by Cra (Settings ▸ AI ▸ Agents ▸ Command line). Cra rewrites this file." in (home / ".local/bin/cra").read_text(), 10),
          (home / ".local/bin/cra").read_text())
    skill = subprocess.run([exe, "--cli", "skill"], env=env, capture_output=True, text=True).stdout
    check("Cra's older skill is this version's", eventually(lambda: (home / ".claude/skills/cra/SKILL.md").read_text() + "\n" == skill, 10))
    check("someone else's skill and missing folders are left alone",
          (home / ".cursor/skills/cra/SKILL.md").read_text() == "---\nname: cra\n---\nsomeone else's skill\n" and not (home / ".agents").exists())

    first = cli("--no-wait", "tabs_list")
    check("the first command asks the user and, with --no-wait, exits 1", first.returncode == 1 and "asking the user to allow Cra CLI" in first.stderr, first)
    # Without --no-wait the command waits for the answer and then runs.
    line = " ".join([shlex.quote(exe), "--cli", "tabs_list"])
    waiting = subprocess.Popen(["/bin/zsh", "-c", line], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    time.sleep(2.5)
    check("it is still waiting while the user hasn't answered", waiting.poll() is None)
    debug("cra://debug?mcpAnswer=allow")
    out, err = waiting.communicate(timeout=30)
    check("the waiting command runs once the user allows it", waiting.returncode == 0 and isinstance(json.loads(out), list)
          and "Waiting for the user to allow Cra CLI in Cra" in err, (waiting.returncode, out[:200], err))
    entry = eventually(lambda: next((a for a in json.loads((profile / "mcp.json").read_text()).get("agents", []) if a.get("name") == "Cra CLI"), None)) or {}
    check("the approval is for the program above the shell, not zsh", "zsh" not in (entry.get("path") or "") and "python" in (entry.get("path") or "").lower(), entry)

    # Commands one after another share their session: a windowless page outlives the command that opened it.
    hidden = value(cli("tab_open", "url=" + url, "windowless=true"))["tabId"]
    check("a windowless page is there for the next command",
          cli("page_wait", "tabId=" + hidden, "text=Hello from the fixture").returncode == 0
          and "Hello from the fixture" in value(cli("page_read", "tabId=" + hidden))["text"])
    check("the next command lists it as its own", any(t["id"] == hidden and t.get("owned") is True for t in value(cli("tabs_list"))))
    default_tabs = value(cli("tabs_list"))
    explicit_false = value(cli("tabs_list", "ownedOnly=false"))
    check("tabs_list ownedOnly=false matches default tabs_list",
          [t["id"] for t in explicit_false] == [t["id"] for t in default_tabs], (explicit_false, default_tabs))
    owned_only = value(cli("tabs_list", "ownedOnly=true"))
    check("tabs_list ownedOnly=true returns only this session's owned tabs",
          [t["id"] for t in owned_only] == [hidden] and all(t.get("owned") is True for t in owned_only), owned_only)
    other = value(cli("--session", "other", "tabs_list"))
    check("another session doesn't see it", not any(t["id"] == hidden for t in other))
    other_owned = value(cli("--session", "other", "tabs_list", "ownedOnly=true"))
    check("another session's ownedOnly=true is empty before it opens a tab", other_owned == [], other_owned)
    # Another program running cra (here a second Python between this suite and the shell) has sessions of its own,
    # whatever name it gives: the session belongs to who runs the command, from the socket.
    import sys
    stranger = subprocess.run([sys.executable, "-c", "import subprocess, sys; sys.exit(subprocess.call(sys.argv[1:]))",
                               exe, "--cli", "tabs_list"], env=env, capture_output=True, text=True, timeout=60)
    check("another program doesn't get the agent's session", stranger.returncode == 0 and not any(t["id"] == hidden for t in json.loads(stranger.stdout)), stranger)
    check("URLs come without escaped slashes", url in cli("tabs_list").stdout)

    # A split pane opened by one command is closed by the next (panes this session didn't open stay).
    tab = value(cli("tab_open", "url=" + url, "select=true"))["tabId"]
    cli("page_wait", "tabId=" + tab, "text=Hello")
    pane = value(cli("tab_open", "url=" + url, "splitWith=" + tab, "select=true"))["tabId"]
    owned_with_sidebar = value(cli("tabs_list", "ownedOnly=true"))
    check("tabs_list ownedOnly=true includes owned sidebar tabs, split panes, and windowless tabs",
          {t["id"] for t in owned_with_sidebar} == {hidden, tab, pane}
          and all(t.get("owned") is True for t in owned_with_sidebar), owned_with_sidebar)
    other_close = cli("--session", "other", "tab_close", "tabId=" + pane)
    check("another session can't close the pane", other_close.returncode == 1, other_close)
    check("the session that opened the pane closes it in a later command", cli("tab_close", "tabId=" + pane).returncode == 0)

    # The pill names the agent that runs the command, not "Cra CLI": the nearest one above the shell (this suite may
    # itself run under an agent, which is farther up).
    value(cli("page_click", "tabId=" + tab, "selector=button", argv0="codex"))
    check("the pill names the agent above the shell", eventually(lambda: "mcp pill: Codex is clicking" in log_path.read_text(errors="replace"), 10),
          [l for l in log_path.read_text(errors="replace").splitlines() if "mcp pill:" in l][-3:])

    # A kept session ends after its grace: its windowless page closes.
    time.sleep(GRACE + 2)
    gone = cli("page_read", "tabId=" + hidden)
    check("a kept session ends after its grace and its windowless page closes", gone.returncode == 1, gone)

    # The pill's Stop reaches a command of the session while another, quicker one came and went beside it (it joined
    # the session, and its end used to leave Stop finding no connection, so the long one ran on).
    steps = json.dumps([{"tool": "page_hover", "arguments": {"selector": "button"}},
                        {"tool": "page_wait", "arguments": {"text": "never on this page", "timeoutMs": 10000}}])
    long = subprocess.Popen(["/bin/zsh", "-c", " ".join(shlex.quote(w) for w in [exe, "--cli", "page_batch", "tabId=" + tab, "steps=" + steps])],
                            env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    time.sleep(2)
    check("a quick command runs beside it", cli("tabs_list").returncode == 0)
    debug("cra://debug?mcpStop=1")
    stopped_at = time.monotonic()
    long.wait(timeout=15)
    check("the pill's Stop ends the session's running command", time.monotonic() - stopped_at < 4 and long.returncode == 1,
          (time.monotonic() - stopped_at, long.returncode, long.stdout.read(), long.stderr.read()))
    check("the next command works after Stop", cli("tabs_list").returncode == 0)

    as_json = cli("--json", "tabs_list")
    check("--json prints one object", as_json.returncode == 0 and json.loads(as_json.stdout)["ok"] is True and isinstance(json.loads(as_json.stdout)["result"], list))
    closed = cli("tab_close", "tabId=" + tab)
    check("tab_close of the selected tab", closed.returncode == 0, (closed.returncode, closed.stdout, closed.stderr))

    # Real-app `--keep`, `sessions`, `keepalive`, and `close` end-to-end checks.
    ctrl_tab = value(cli("--session", "ctrl-e2e", "--keep", "12", "tab_open", "url=" + url, "windowless=true"))["tabId"]
    listed = value(cli("--json", "sessions"))["result"]["sessions"]
    ctrl_row = next((s for s in listed if s["session"] == "ctrl-e2e"), None)
    check("sessions lists kept session with windowless tab",
          ctrl_row is not None and ctrl_row["state"] == "kept" and ctrl_row["windowlessTabs"] == 1, listed)
    import sys
    stranger_sessions = subprocess.run([sys.executable, "-c", "import subprocess, sys; sys.exit(subprocess.call(sys.argv[1:]))",
                                        exe, "--cli", "--json", "sessions"], env=env, capture_output=True, text=True, timeout=60)
    other_listed = value(stranger_sessions)["result"]["sessions"]
    check("sessions is owner-scoped across callers", not any(s["session"] == "ctrl-e2e" for s in other_listed), other_listed)
    ka = value(cli("--json", "keepalive", "ctrl-e2e", "15"))["result"]
    check("keepalive extends kept session", ka["session"] == "ctrl-e2e" and ka["state"] == "kept" and ka["graceSeconds"] >= 14, ka)
    ka_short = value(cli("--json", "keepalive", "ctrl-e2e", "2"))["result"]
    check("keepalive does not shorten an existing longer lease", ka_short["graceSeconds"] >= 10, ka_short)
    def raw_ctl(method, params):
        with socket.socket(socket.AF_UNIX) as sock:
            sock.settimeout(10)
            sock.connect(str(profile / "mcp.sock"))
            f = sock.makefile("r")
            for req in [
                {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "Cra CLI", "version": "1.0"}, "_meta": {"craSession": ""}}},
                {"jsonrpc": "2.0", "method": "notifications/initialized"},
                {"jsonrpc": "2.0", "id": 2, "method": method, "params": params},
            ]:
                sock.sendall((json.dumps(req) + "\n").encode())
            while True:
                msg = json.loads(f.readline())
                if msg.get("id") == 2:
                    return msg["result"]
    bad_null = raw_ctl("_cra/close", {"session": None})
    bad_num = raw_ctl("_cra/keepalive", {"session": 123, "seconds": 60})
    check("_cra/close and _cra/keepalive reject non-string session",
          bad_null.get("isError") is True and bad_num.get("isError") is True, (bad_null, bad_num))
    closed = value(cli("--json", "close", "ctrl-e2e"))["result"]
    check("close ends idle kept session", closed == {"closed": "ctrl-e2e"}, closed)
    check("closed session windowless tab is gone", cli("--session", "ctrl-e2e", "page_read", "tabId=" + ctrl_tab).returncode == 1)
finally:
    debug("cra://debug?quit=1")
    try:
        process.wait(timeout=20)
    except Exception:
        process.terminate()
        process.wait(timeout=10)
    server.shutdown()

# With no Cra running, cra opens this one hidden on the same data folder (as the bridge does, MCPAgentLaunch), when
# Allow local agents to control Cra is on in its saved settings, which a Cra it opens reads. Off: it says so and exits 3.
def build_pids():
    return set(subprocess.run(["pgrep", "-f", exe], capture_output=True, text=True).stdout.split())
before = build_pids()
agents_on = subprocess.run(["defaults", "read", info_bundle_id, "mcpEnabled"], capture_output=True, text=True).stdout.strip() == "1"
off = subprocess.run([exe, "--cli", "tabs_list"], env=env, capture_output=True, text=True, timeout=70)
opened = build_pids() - before
try:
    if agents_on:
        check("with Cra gone the command opens it hidden and runs", off.returncode == 0 and isinstance(json.loads(off.stdout), list), off)
        # It quits once agents are done: the kept session's grace (30 s), then MCPAutoQuit's 15 s.
        check("the Cra cra opened quits by itself", eventually(lambda: not (build_pids() & opened), 120), opened)
    else:
        check("with agents off the command says so and exits 3", off.returncode == 3 and "Allow local agents" in off.stderr, off)
finally:
    for pid in build_pids() & opened:
        subprocess.run(["kill", pid])
shutil.rmtree(folder, ignore_errors=True)
print(f"mcp_cli: {len(checks)} checks passed")
