"""Exercise the production stdio bridge against a local Unix peer, without Chromium."""
import json
import pathlib
import socket
import subprocess
import sys
import tempfile
import threading
import time

with tempfile.TemporaryDirectory(prefix="cra-mcp-wire-", dir="/tmp") as folder:
    path = str(pathlib.Path(folder) / "socket")
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(path)
    listener.listen()
    failures = []

    def serve():
        try:
            peer, _ = listener.accept()
            with peer, peer.makefile("rb") as reader:
                for line in reader:
                    request = json.loads(line)
                    peer.sendall(json.dumps({"jsonrpc": "2.0", "id": request["id"], "result": {}}).encode() + b"\n")
        except Exception as error:
            failures.append(error)

    worker = threading.Thread(target=serve, daemon=True)
    worker.start()
    payload = b"".join(json.dumps({"jsonrpc": "2.0", "id": i, "method": "ping"}).encode() + b"\n" for i in range(20))
    # A call over 1 MB in the middle is answered by the bridge with its id and never sent; the calls after it still
    # reach Cra (before, the bridge stopped reading and the agent lost Cra's tools for the rest of its session).
    oversize = (b'{"jsonrpc":"2.0","id":"big","method":"tools/call","params":{"name":"page_fill","arguments":{"text":"'
                + b"x" * (1_048_576 + 10) + b'"}}}\n')
    after = json.dumps({"jsonrpc": "2.0", "id": 20, "method": "ping"}).encode() + b"\n"
    result = subprocess.run([sys.argv[1], "--mcp", path], input=payload + oversize + after, capture_output=True, timeout=15)
    assert result.returncode == 0, result.stderr
    replies = [json.loads(line) for line in result.stdout.splitlines()]
    big = [r for r in replies if r["id"] == "big"]
    assert len(big) == 1 and big[0]["error"]["code"] == -32600 and "over 1 MB" in big[0]["error"]["message"], big
    assert [r["id"] for r in replies if r["id"] != "big"] == list(range(21)), replies
    worker.join(timeout=5)
    assert not worker.is_alive() and not failures, failures
    listener.close()
    missing = subprocess.run([sys.argv[1], "--mcp", path + "-missing"], input=b"", capture_output=True, timeout=5)
    assert missing.returncode != 0 and not missing.stdout and missing.stderr
print("MCP bridge: 20 pipelined requests drain at EOF; an oversize call is answered and skipped; unavailable server fails on stderr")

# #1570 (locked by MCPOnDemandTests and mcp-agent-launch-stays-hidden).
# A bridge whose Cra isn't running answers the agent's handshake itself (Claude Code starts every MCP server with each
# session, used or not) and reaches Cra only on the first tool call: before, every agent session opened Cra.
with tempfile.TemporaryDirectory(prefix="cra-mcp-demand-", dir="/tmp") as folder:
    path = str(pathlib.Path(folder) / "mcp.sock")

    def line(message):
        return json.dumps(message).encode() + b"\n"

    initialize = {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {
        "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "2.1.332"}}}
    initialized = {"jsonrpc": "2.0", "method": "notifications/initialized"}
    handshake = line(initialize) + line(initialized) + line({"jsonrpc": "2.0", "id": 1, "method": "ping"}) \
        + line({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})

    # The handshake alone: answered, nothing connects, and the bridge ends with the agent.
    result = subprocess.run([sys.argv[1], "--mcp-on-demand", path], input=handshake, capture_output=True, timeout=15)
    assert result.returncode == 0, result.stderr
    replies = [json.loads(l) for l in result.stdout.splitlines()]
    assert [r["id"] for r in replies] == [0, 1, 2], replies
    assert replies[0]["result"]["serverInfo"]["name"] == "cra" and replies[0]["result"]["protocolVersion"] == "2025-06-18", replies[0]
    names = [t["name"] for t in replies[2]["result"]["tools"]]
    assert "tab_open" in names and "page_evaluate" not in names and "history_search" not in names, names
    # The tools the user allowed in that Cra's mcp.json are listed, as that Cra lists them.
    (pathlib.Path(folder) / "mcp.json").write_text(json.dumps({"allowsScripts": True, "allowsHistory": True}))
    result = subprocess.run([sys.argv[1], "--mcp-on-demand", path], input=handshake, capture_output=True, timeout=15)
    names = [t["name"] for t in [json.loads(l) for l in result.stdout.splitlines()][2]["result"]["tools"]]
    assert "page_evaluate" in names and "history_search" in names, names

    bridge = subprocess.Popen([sys.argv[1], "--mcp-on-demand", path], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE)
    bridge.stdin.write(handshake)
    call = {"jsonrpc": "2.0", "id": "call", "method": "tools/call", "params": {"name": "tabs_list", "arguments": {}}}
    # No Cra to reach: the call fails and the session goes on.
    bridge.stdin.write(line(call))
    bridge.stdin.flush()
    for expected in [0, 1, 2]:
        assert json.loads(bridge.stdout.readline())["id"] == expected
    failed = json.loads(bridge.stdout.readline())
    assert failed["id"] == "call" and failed["result"]["isError"] and "didn't open" in failed["result"]["content"][0]["text"], failed

    # Cra listens now: the next call reaches it after the session's initialize and notification, and Cra's answer to
    # the replayed initialize isn't passed on again.
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(path)
    listener.listen()
    received = []

    def cra():
        peer, _ = listener.accept()
        with peer, peer.makefile("rb") as reader:
            for raw in reader:
                request = json.loads(raw)
                received.append(request)
                if "id" in request:
                    value = {"serverInfo": {"name": "cra"}} if request["method"] == "initialize" else {"tabs": []}
                    peer.sendall(line({"jsonrpc": "2.0", "id": request["id"], "result": value}))

    worker = threading.Thread(target=cra, daemon=True)
    worker.start()
    bridge.stdin.write(line(dict(call, id="again")) + line({"jsonrpc": "2.0", "id": 3, "method": "ping"}))
    bridge.stdin.close()
    rest = [json.loads(l) for l in bridge.stdout.read().splitlines()]
    assert bridge.wait(timeout=15) == 0, bridge.stderr.read()
    assert [r["id"] for r in rest] == ["again", 3] and rest[0]["result"] == {"tabs": []}, rest
    worker.join(timeout=5)
    assert [r.get("method") for r in received] == ["initialize", "notifications/initialized", "tools/call", "ping"], received
    assert received[0] == initialize, received[0]
    listener.close()
print("MCP bridge on demand (#1570): handshake answered without Cra, with its mcp.json's tools; first tool call reaches Cra after the replayed handshake")

# --repl-only bridge flag: hot connection injection (preserving pre-init ping and disarming after initialize),
# cold-start on-demand with allowsRepl on/off + replay consistency, and malformed flag exit code 2.
for bad_args in [
    ["--mcp"],
    ["--mcp", "--repl-only"],
    ["--mcp", ""],
    ["--mcp", "--repl-only", "--repl-only", "/tmp/x.sock"],
    ["--mcp", "--unknown", "/tmp/x.sock"],
    ["--mcp", "/tmp/a.sock", "/tmp/b.sock"],
]:
    bad = subprocess.run([sys.argv[1], *bad_args], input=b"", capture_output=True, timeout=5)
    assert bad.returncode == 2 and not bad.stdout and b"Usage: Cra --mcp [--repl-only] <socket-path>" in bad.stderr, (bad_args, bad)

with tempfile.TemporaryDirectory(prefix="cra-mcp-repl-hot-", dir="/tmp") as folder:
    path = str(pathlib.Path(folder) / "mcp.sock")
    for flag_order in (["--mcp", "--repl-only", path], ["--mcp", path, "--repl-only"]):
        if pathlib.Path(path).exists():
            pathlib.Path(path).unlink()
        listener = socket.socket(socket.AF_UNIX)
        listener.bind(path)
        listener.listen()
        seen = []

        def serve_hot():
            peer, _ = listener.accept()
            with peer, peer.makefile("rb") as reader:
                for raw in reader:
                    req = json.loads(raw)
                    seen.append(req)
                    if "id" in req:
                        peer.sendall(json.dumps({"jsonrpc": "2.0", "id": req["id"], "result": {}}).encode() + b"\n")

        worker = threading.Thread(target=serve_hot, daemon=True)
        worker.start()
        pre_ping = {"jsonrpc": "2.0", "id": "p0", "method": "ping"}
        first_init = {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-11-25",
            "capabilities": {"experimental": {"cra.payload": {}}},
            "clientInfo": {"name": "codex", "version": "1.0"},
        }}
        dup_init = {"jsonrpc": "2.0", "id": 2, "method": "initialize", "params": {
            "protocolVersion": "2025-11-25",
            "capabilities": {},
            "clientInfo": {"name": "codex", "version": "1.0"},
        }}
        wire = b"".join(json.dumps(m).encode() + b"\n" for m in (pre_ping, first_init, dup_init))
        res = subprocess.run([sys.argv[1], *flag_order], input=wire, capture_output=True, timeout=15)
        assert res.returncode == 0, res.stderr
        worker.join(timeout=5)
        listener.close()
        assert len(seen) == 3, seen
        assert seen[0] == pre_ping, seen[0]
        exp = seen[1]["params"]["capabilities"]["experimental"]
        assert exp == {"cra.payload": {}, "cra.replOnly": {}}, seen[1]
        assert seen[2] == dup_init, seen[2]

with tempfile.TemporaryDirectory(prefix="cra-mcp-repl-demand-", dir="/tmp") as folder:
    def line(message):
        return json.dumps(message).encode() + b"\n"

    init_plain = {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {
        "protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "2.1.332"}}}
    initialized = {"jsonrpc": "2.0", "method": "notifications/initialized"}
    pre_ping = {"jsonrpc": "2.0", "id": 1, "method": "ping"}
    list_req = {"jsonrpc": "2.0", "id": 2, "method": "tools/list"}
    call_req = {"jsonrpc": "2.0", "id": "c1", "method": "tools/call", "params": {"name": "tabs_list", "arguments": {}}}

    # 1. Cold start with allowsRepl=false (default): no cra.replOnly advertised, full default list, replay strips cra.replOnly.
    off_dir = pathlib.Path(folder) / "off"
    off_dir.mkdir()
    off_sock = str(off_dir / "mcp.sock")
    off_listener = socket.socket(socket.AF_UNIX)
    off_listener.bind(off_sock)
    off_listener.listen()
    off_received = []

    def serve_off():
        peer, _ = off_listener.accept()
        with peer, peer.makefile("rb") as reader:
            for raw in reader:
                req = json.loads(raw)
                off_received.append(req)
                if "id" in req:
                    val = {"serverInfo": {"name": "cra"}} if req["method"] == "initialize" else {"tabs": []}
                    peer.sendall(line({"jsonrpc": "2.0", "id": req["id"], "result": val}))

    off_worker = threading.Thread(target=serve_off, daemon=True)
    off_worker.start()
    off_bridge = subprocess.Popen([sys.argv[1], "--mcp-on-demand", "--repl-only", off_sock],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    off_bridge.stdin.write(line(pre_ping) + line(init_plain) + line(initialized) + line(list_req) + line(call_req))
    off_bridge.stdin.close()
    off_replies = [json.loads(l) for l in off_bridge.stdout.read().splitlines()]
    assert off_bridge.wait(timeout=15) == 0, off_bridge.stderr.read()
    off_worker.join(timeout=5)
    off_listener.close()
    assert [r["id"] for r in off_replies] == [1, 0, 2, "c1"], off_replies
    assert "experimental" not in off_replies[1]["result"]["capabilities"], off_replies[1]
    assert "browser_repl" not in off_replies[1]["result"]["instructions"], off_replies[1]
    off_names = [t["name"] for t in off_replies[2]["result"]["tools"]]
    assert len(off_names) == 37 and "browser_repl" not in off_names, off_names
    assert off_received[0]["method"] == "initialize"
    assert "experimental" not in off_received[0]["params"]["capabilities"], off_received[0]

    # 2. Cold start with allowsRepl=true: advertises cra.replOnly, REPL-aware instructions, 1-tool list, replays cra.replOnly.
    on_dir = pathlib.Path(folder) / "on"
    on_dir.mkdir()
    (on_dir / "mcp.json").write_text(json.dumps({"allowsRepl": True}))
    on_sock = str(on_dir / "mcp.sock")
    on_listener = socket.socket(socket.AF_UNIX)
    on_listener.bind(on_sock)
    on_listener.listen()
    on_received = []

    def serve_on():
        peer, _ = on_listener.accept()
        with peer, peer.makefile("rb") as reader:
            for raw in reader:
                req = json.loads(raw)
                on_received.append(req)
                if "id" in req:
                    val = {"serverInfo": {"name": "cra"}} if req["method"] == "initialize" else {"tabs": []}
                    peer.sendall(line({"jsonrpc": "2.0", "id": req["id"], "result": val}))

    on_worker = threading.Thread(target=serve_on, daemon=True)
    on_worker.start()
    on_bridge = subprocess.Popen([sys.argv[1], "--mcp-on-demand", on_sock, "--repl-only"],
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    on_bridge.stdin.write(line(pre_ping) + line(init_plain) + line(initialized) + line(list_req) + line(call_req))
    on_bridge.stdin.close()
    on_replies = [json.loads(l) for l in on_bridge.stdout.read().splitlines()]
    assert on_bridge.wait(timeout=15) == 0, on_bridge.stderr.read()
    on_worker.join(timeout=5)
    on_listener.close()
    assert [r["id"] for r in on_replies] == [1, 0, 2, "c1"], on_replies
    assert on_replies[1]["result"]["capabilities"]["experimental"]["cra.replOnly"] == {}, on_replies[1]
    assert "browser_repl" in on_replies[1]["result"]["instructions"] and "cra.help([tool])" in on_replies[1]["result"]["instructions"], on_replies[1]
    assert [t["name"] for t in on_replies[2]["result"]["tools"]] == ["browser_repl"], on_replies[2]
    assert on_received[0]["method"] == "initialize"
    assert on_received[0]["params"]["capabilities"]["experimental"]["cra.replOnly"] == {}, on_received[0]
print("MCP bridge --repl-only: hot injection, cold-start allowsRepl on/off replay, and malformed flag exit 2 passed")

# #2567 (locked by MCPOnDemandTests).
# Cra quits or restarts, for an update say, while an agent's bridge is connected: the bridge ended with it, and Claude's
# desktop app doesn't start a local server again, so Cra's tools were gone until Claude restarted. The bridge stays: the
# call Cra never answered fails, the handshake is answered here meanwhile, and the next call reaches the new Cra after
# the session's own handshake.
with tempfile.TemporaryDirectory(prefix="cra-mcp-restart-", dir="/tmp") as folder:
    path = str(pathlib.Path(folder) / "mcp.sock")

    def line(message):
        return json.dumps(message).encode() + b"\n"

    def request(id, method, **params):
        return {"jsonrpc": "2.0", "id": id, "method": method, "params": params}

    def tool(id, name="tabs_list"):
        return request(id, "tools/call", name=name, arguments={})

    class Browser:
        """A Cra on the socket: answers what it gets, and quits without an answer on the tool `tab_close`."""

        def __init__(self, name, quits=True):
            self.name, self.quits, self.received = name, quits, []
            self.listener = socket.socket(socket.AF_UNIX)
            self.listener.bind(path)
            self.listener.listen()
            self.worker = threading.Thread(target=self.serve, daemon=True)
            self.worker.start()

        def serve(self):
            peer, _ = self.listener.accept()
            with peer, peer.makefile("rb") as reader:
                for raw in reader:
                    got = json.loads(raw)
                    self.received.append(got)
                    if got.get("params", {}).get("name") == "tab_close":
                        break
                    if "id" in got:
                        peer.sendall(line({"id": got["id"], "jsonrpc": "2.0", "result": {"from": self.name}}))
                # A Cra that quits removes its socket first (MCPListener.stop). One that goes on (Take Over) keeps it.
                if self.quits:
                    self.listener.close()
                    pathlib.Path(path).unlink()
                peer.shutdown(socket.SHUT_RDWR)

        def gone(self):
            self.worker.join(timeout=5)
            assert not self.worker.is_alive(), self.received
            return [(r.get("method"), r.get("id")) for r in self.received]

    first = Browser("first")
    bridge = subprocess.Popen([sys.argv[1], "--mcp", path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def say(*messages):
        bridge.stdin.write(b"".join(line(m) for m in messages))
        bridge.stdin.flush()

    def hear(count):
        """The next `count` answers, in any order: Cra's and the bridge's own come from two threads."""
        answers = [bridge.stdout.readline() for _ in range(count)]
        assert all(answers), ("the bridge ended with Cra", bridge.wait(timeout=5), bridge.stderr.read())
        answers = [json.loads(a) for a in answers]
        return {a["id"]: a for a in answers}

    hello = request(0, "initialize", protocolVersion="2025-06-18", capabilities={}, clientInfo={"name": "claude-ai", "version": "1"})
    ready = {"jsonrpc": "2.0", "method": "notifications/initialized"}
    say(hello, ready, tool("a"))
    assert hear(2)["a"]["result"] == {"from": "first"}
    say({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": "a"}}, tool("lost", "tab_close"))
    lost = hear(1)["lost"]
    assert lost["result"]["isError"] and "closed before it answered" in lost["result"]["content"][0]["text"], lost
    assert first.gone()[:3] == [("initialize", 0), ("notifications/initialized", None), ("tools/call", "a")]

    # No Cra: the handshake's requests are answered here, and a call fails with the session going on.
    say(request(1, "ping"), request(2, "tools/list"), tool("gap"))
    answers = hear(3)
    assert answers[1]["result"] == {} and len(answers[2]["result"]["tools"]) == 37, answers
    assert answers["gap"]["result"]["isError"] and "didn't open" in answers["gap"]["result"]["content"][0]["text"], answers

    # Cra is back, twice: each time the call reaches it after the session's handshake (no old cancellation), whose
    # answer the agent doesn't get a second time.
    for name in ("second", "third"):
        browser = Browser(name)
        say(tool(name))
        assert hear(1)[name]["result"] == {"from": name}
        say(tool("end " + name, "tab_close"))
        assert hear(1)["end " + name]["result"]["isError"]
        assert browser.gone() == [("initialize", 0), ("notifications/initialized", None), ("tools/call", name),
                                  ("tools/call", "end " + name)], browser.received

    # The agent leaves with no Cra connected: the bridge ends, and its log says each time Cra closed.
    rest, errors = bridge.communicate(timeout=10)
    assert bridge.returncode == 0 and rest == b"", (bridge.returncode, rest, errors)
    assert errors.count(b"Cra closed the connection") == 3, errors

    # Idle cleanup leaves the listener and agent running. A call crossing the notice wins.
    with socket.socket(socket.AF_UNIX) as listener:
        listener.bind(path)
        listener.listen()
        listener.settimeout(5)
        bridge = subprocess.Popen([sys.argv[1], "--mcp", path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        say(hello, ready, tool("busy"))
        idle = b'{"jsonrpc":"2.0","method":"notifications/cra/idle"}\n'
        with listener.accept()[0] as peer, peer.makefile("rb") as reader:
            peer.settimeout(5)
            assert [json.loads(reader.readline()) for _ in range(3)] == [hello, ready, tool("busy")]
            peer.sendall(line({"jsonrpc": "2.0", "id": 0, "result": {}}) + idle
                         + line({"jsonrpc": "2.0", "id": "busy", "result": {}}) + idle)
            assert set(hear(2)) == {0, "busy"}
            assert reader.readline() == b""
        say(request("still here", "ping"))
        assert hear(1)["still here"]["result"] == {}
        say(tool("back"))
        with listener.accept()[0] as peer, peer.makefile("rb") as reader:
            peer.settimeout(5)
            assert [json.loads(reader.readline()) for _ in range(3)] == [hello, ready, tool("back")]
            peer.sendall(line({"jsonrpc": "2.0", "id": 0, "result": {}})
                         + line({"jsonrpc": "2.0", "id": "back", "result": {}}))
            assert hear(1)["back"]["result"] == {}
            bridge.stdin.close()
            assert reader.readline() == b""
        assert bridge.wait(timeout=5) == 0 and bridge.stdout.read() == b""
    pathlib.Path(path).unlink()

    # Take Over: Cra goes on and only closes this agent's connection. The agent is stopped, so its bridge ends too and no
    # later call can reach Cra through it.
    stopper = Browser("stopper", quits=False)
    bridge = subprocess.Popen([sys.argv[1], "--mcp", path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    say(hello, ready, tool("a"))
    assert hear(2)["a"]["result"] == {"from": "stopper"}
    say(tool("stopped", "tab_close"), tool("later"))
    assert bridge.wait(timeout=10) == 0
    assert bridge.stdout.read() == b"" and b"ended this agent's connection" in bridge.stderr.read()
    assert ("tools/call", "later") not in stopper.gone()
    stopper.listener.close()
print("MCP bridge after a restart (#2567): it stays, answers the lost call, and reaches each new Cra after the session's handshake; Take Over still ends it")

# On-demand replay/send failure cleanup and full-server refusal (#459 / #2567):
# 1. Peer closes and unlinks immediately after accept() during .needsCra replay -> no leaked Unix socket FD,
#    immediate closedReply, local handshake continues, next Cra succeeds, EOF exits 0.
# 2. Peer answers replay[0] with fullReply and closes while a large tools/call write is in flight (both cold-start
#    and post-restart reconnect) -> agent gets exactly one refusal reply (not closedReply), no leaked FD,
#    cold-start exits 1, reconnect stays alive and recovers.
def unix_socket_fds(pid):
    res = subprocess.run(["/usr/sbin/lsof", "-n", "-a", "-p", str(pid), "-U"], capture_output=True, text=True)
    return [
        line for line in res.stdout.splitlines()[1:]
        if line.strip() and "/var/run/" not in line and "/System/" not in line
    ]

def serve_full_once(sock_path):
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(sock_path)
    listener.listen()
    def run():
        peer, _ = listener.accept()
        try:
            with peer.makefile("rb") as reader:
                first = json.loads(reader.readline())
            reply = {"jsonrpc": "2.0", "id": first.get("id"), "error": {
                "code": -32001,
                "message": "Cra already has 32 agent connections open. Close an agent session you aren't using, then reconnect.",
            }}
            peer.sendall(json.dumps(reply).encode() + b"\n")
            peer.shutdown(socket.SHUT_RDWR)
        finally:
            peer.close()
    worker = threading.Thread(target=run, daemon=True)
    worker.start()
    return listener, worker

with tempfile.TemporaryDirectory(prefix="cra-mcp-replay-fail-", dir="/tmp") as folder:
    path = str(pathlib.Path(folder) / "mcp.sock")

    def line(message):
        return json.dumps(message).encode() + b"\n"

    def request(id, method, **params):
        return {"jsonrpc": "2.0", "id": id, "method": method, "params": params}

    # Case 1: peer accepts and immediately unlinks + closes with a >SO_SNDBUF initialize replay.
    big_init = request(0, "initialize", protocolVersion="2025-06-18", capabilities={},
                       clientInfo={"name": "claude-code", "version": "2.1.332"},
                       _meta={"pad": "p" * 262_144})
    ready = {"jsonrpc": "2.0", "method": "notifications/initialized"}
    bridge = subprocess.Popen([sys.argv[1], "--mcp-on-demand", path],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    bridge.stdin.write(line(big_init) + line(ready))
    bridge.stdin.flush()
    assert json.loads(bridge.stdout.readline())["id"] == 0
    assert unix_socket_fds(bridge.pid) == [], unix_socket_fds(bridge.pid)

    dead_listener = socket.socket(socket.AF_UNIX)
    dead_listener.bind(path)
    dead_listener.listen()
    def accept_and_drop():
        peer, _ = dead_listener.accept()
        pathlib.Path(path).unlink()
        dead_listener.close()
        peer.close()
    dropper = threading.Thread(target=accept_and_drop, daemon=True)
    dropper.start()

    bridge.stdin.write(line(request("dropped", "tools/call", name="tabs_list", arguments={})))
    bridge.stdin.flush()
    dropped = json.loads(bridge.stdout.readline())
    dropper.join(timeout=5)
    assert dropped["id"] == "dropped" and dropped["result"]["isError"] is True, dropped
    assert "closed before it answered" in dropped["result"]["content"][0]["text"], dropped
    leaked = unix_socket_fds(bridge.pid)
    assert leaked == [], f"leaked Unix socket fd after failed replay: {leaked}"

    # Handshake continues locally, then next Cra receives the replayed initialize + call and exits cleanly.
    bridge.stdin.write(line(request(1, "ping")) + line(request(2, "tools/list")))
    bridge.stdin.flush()
    assert json.loads(bridge.stdout.readline())["id"] == 1
    assert len(json.loads(bridge.stdout.readline())["result"]["tools"]) == 37

    ok_listener = socket.socket(socket.AF_UNIX)
    ok_listener.bind(path)
    ok_listener.listen()
    seen = []
    def serve_ok():
        peer, _ = ok_listener.accept()
        with peer, peer.makefile("rb") as reader:
            for raw in reader:
                req = json.loads(raw)
                seen.append(req.get("method"))
                if "id" in req:
                    val = {"serverInfo": {"name": "cra"}} if req["method"] == "initialize" else {"ok": True}
                    peer.sendall(line({"jsonrpc": "2.0", "id": req["id"], "result": val}))
    ok_worker = threading.Thread(target=serve_ok, daemon=True)
    ok_worker.start()
    bridge.stdin.write(line(request("after", "tools/call", name="tabs_list", arguments={})))
    bridge.stdin.close()
    after = json.loads(bridge.stdout.readline())
    assert after["id"] == "after" and after["result"] == {"ok": True}, after
    assert bridge.stdout.read() == b""
    assert bridge.wait(timeout=10) == 0, bridge.stderr.read()
    ok_worker.join(timeout=5)
    ok_listener.close()
    pathlib.Path(path).unlink(missing_ok=True)
    assert seen == ["initialize", "notifications/initialized", "tools/call"], seen

    # Case 2a: cold-start --mcp-on-demand hits a full Cra during replay with a >SO_SNDBUF tools/call.
    small_init = request(0, "initialize", protocolVersion="2025-06-18", capabilities={},
                         clientInfo={"name": "claude-code", "version": "2.1.332"})
    big_call = request("full-cold", "tools/call", name="page_fill", arguments={"text": "x" * 262_144})
    full_listener, full_worker = serve_full_once(path)
    try:
        bridge = subprocess.Popen([sys.argv[1], "--mcp-on-demand", path],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        bridge.stdin.write(line(small_init) + line(ready))
        bridge.stdin.flush()
        assert json.loads(bridge.stdout.readline())["id"] == 0
        bridge.stdin.write(line(big_call))
        bridge.stdin.flush()
        rest, err = bridge.communicate(timeout=10)
        full_worker.join(timeout=5)
        assert bridge.returncode == 1, (bridge.returncode, rest, err)
        replies = [json.loads(l) for l in rest.splitlines()]
        assert len(replies) == 1 and replies[0]["id"] == "full-cold", (replies, err)
        assert replies[0]["result"]["isError"] is True, replies[0]
        assert "32 agent connections" in replies[0]["result"]["content"][0]["text"], replies[0]
        assert b"32 agent connections" in err, err
    finally:
        full_listener.close()
        pathlib.Path(path).unlink(missing_ok=True)

    # Case 2b: post-restart reconnect (--mcp, again == true) hits a full Cra during replay with a >SO_SNDBUF tools/call.
    first_listener = socket.socket(socket.AF_UNIX)
    first_listener.bind(path)
    first_listener.listen()
    def serve_first():
        peer, _ = first_listener.accept()
        with peer, peer.makefile("rb") as reader:
            for raw in reader:
                req = json.loads(raw)
                if req.get("params", {}).get("name") == "tab_close":
                    break
                if "id" in req:
                    peer.sendall(line({"jsonrpc": "2.0", "id": req["id"], "result": {"from": "first"}}))
            first_listener.close()
            pathlib.Path(path).unlink()
            peer.shutdown(socket.SHUT_RDWR)
    first_worker = threading.Thread(target=serve_first, daemon=True)
    first_worker.start()

    bridge = subprocess.Popen([sys.argv[1], "--mcp", path],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    bridge.stdin.write(line(small_init) + line(ready) + line(request("a", "tools/call", name="tabs_list", arguments={})))
    bridge.stdin.flush()
    first_replies = {json.loads(bridge.stdout.readline())["id"] for _ in range(2)}
    assert first_replies == {0, "a"}, first_replies
    bridge.stdin.write(line(request("lost", "tools/call", name="tab_close", arguments={})))
    bridge.stdin.flush()
    lost = json.loads(bridge.stdout.readline())
    assert lost["id"] == "lost" and lost["result"]["isError"] is True, lost
    first_worker.join(timeout=5)

    full_listener, full_worker = serve_full_once(path)
    try:
        bridge.stdin.write(line(dict(big_call, id="full-again")))
        bridge.stdin.flush()
        full_reply = json.loads(bridge.stdout.readline())
        full_worker.join(timeout=5)
        assert full_reply["id"] == "full-again" and full_reply["result"]["isError"] is True, full_reply
        assert "32 agent connections" in full_reply["result"]["content"][0]["text"], full_reply
        # On refusal, forward writes the reply right before signaling main to close(fd); wait briefly for that close.
        deadline = time.monotonic() + 2.0
        leaked = unix_socket_fds(bridge.pid)
        while leaked and time.monotonic() < deadline:
            time.sleep(0.01)
            leaked = unix_socket_fds(bridge.pid)
        assert leaked == [], f"leaked Unix socket fd after refused reconnect: {leaked}"
    finally:
        full_listener.close()
        pathlib.Path(path).unlink(missing_ok=True)

    # Verify reconnect bridge stays alive, emits no duplicate reply, and recovers on next Cra.
    bridge.stdin.write(line(request(10, "ping")) + line(request(11, "tools/list")))
    bridge.stdin.flush()
    local_replies = [json.loads(bridge.stdout.readline()), json.loads(bridge.stdout.readline())]
    assert [r["id"] for r in local_replies] == [10, 11], local_replies

    recovered_listener = socket.socket(socket.AF_UNIX)
    recovered_listener.bind(path)
    recovered_listener.listen()
    def serve_recovered():
        peer, _ = recovered_listener.accept()
        with peer, peer.makefile("rb") as reader:
            for raw in reader:
                req = json.loads(raw)
                if "id" in req:
                    peer.sendall(line({"jsonrpc": "2.0", "id": req["id"], "result": {"from": "recovered"}}))
    rec_worker = threading.Thread(target=serve_recovered, daemon=True)
    rec_worker.start()
    bridge.stdin.write(line(request("ok", "tools/call", name="tabs_list", arguments={})))
    bridge.stdin.close()
    ok = json.loads(bridge.stdout.readline())
    assert ok["id"] == "ok" and ok["result"] == {"from": "recovered"}, ok
    rest, err = bridge.communicate(timeout=10)
    assert bridge.returncode == 0 and rest == b"", (bridge.returncode, rest, err)
    assert b"32 agent connections" in err and b"Cra closed the connection" in err, err
    rec_worker.join(timeout=5)
    recovered_listener.close()
    pathlib.Path(path).unlink(missing_ok=True)

    # Case 2c: repeated !replayed (large notifications/initialized > SO_SNDBUF) + fullReply never drops the refusal.
    big_ready = {"jsonrpc": "2.0", "method": "notifications/initialized", "params": {"pad": "p" * 262_144}}
    for attempt in range(10):
        full_listener, full_worker = serve_full_once(path)
        try:
            bridge = subprocess.Popen([sys.argv[1], "--mcp-on-demand", path],
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            bridge.stdin.write(line(small_init) + line(big_ready))
            bridge.stdin.flush()
            assert json.loads(bridge.stdout.readline())["id"] == 0
            bridge.stdin.write(line(request(f"full-replay-{attempt}", "tools/call", name="tabs_list", arguments={})))
            bridge.stdin.flush()
            rest, err = bridge.communicate(timeout=10)
            full_worker.join(timeout=5)
            assert bridge.returncode == 1, (attempt, bridge.returncode, rest, err)
            replies = [json.loads(l) for l in rest.splitlines()]
            assert len(replies) == 1 and replies[0]["id"] == f"full-replay-{attempt}", (attempt, replies, err)
            assert replies[0]["result"]["isError"] is True, (attempt, replies[0])
            assert "32 agent connections" in replies[0]["result"]["content"][0]["text"], (attempt, replies[0])
            assert b"32 agent connections" in err, (attempt, err)
        finally:
            full_listener.close()
            pathlib.Path(path).unlink(missing_ok=True)
print("MCP bridge replay/send failure cleanup: no leaked fd, full-server refusal preserved on cold-start and reconnect, recovery clean")

# Real CFBundleShortVersionString in initialize serverInfo.version:
# unbundled harness reports "unknown" (never hardcoded "1.0.0"); a bundled .app reports its Info.plist version,
# and whitespace-only or unexpanded "__VERSION__" values fall back to "unknown".
import plistlib
import shutil

with tempfile.TemporaryDirectory(prefix="cra-mcp-version-", dir="/tmp") as folder:
    root = pathlib.Path(folder)
    sock = str(root / "mcp.sock")
    init_req = json.dumps({
        "jsonrpc": "2.0", "id": 0, "method": "initialize",
        "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}},
    }).encode() + b"\n"

    unbundled = subprocess.run([sys.argv[1], "--mcp-on-demand", sock], input=init_req, capture_output=True, timeout=15)
    assert unbundled.returncode == 0, unbundled.stderr
    unbundled_reply = json.loads(unbundled.stdout.splitlines()[0])
    assert unbundled_reply["result"]["serverInfo"] == {"name": "cra", "version": "unknown"}, unbundled_reply

    def run_bundled(name, short_version):
        app = root / f"{name}.app"
        macos = app / "Contents" / "MacOS"
        macos.mkdir(parents=True)
        exe = macos / "Cra"
        shutil.copy2(sys.argv[1], exe)
        info = {
            "CFBundleExecutable": "Cra",
            "CFBundleIdentifier": f"dk.kildahl.cra.test.{name}",
            "CFBundleName": "Cra",
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
        }
        if short_version is not None:
            info["CFBundleShortVersionString"] = short_version
        (app / "Contents" / "Info.plist").write_bytes(plistlib.dumps(info))
        res = subprocess.run([str(exe), "--mcp-on-demand", sock], input=init_req, capture_output=True, timeout=15)
        assert res.returncode == 0, (name, res.stderr)
        return json.loads(res.stdout.splitlines()[0])["result"]["serverInfo"]

    assert run_bundled("valid", "0.9.42") == {"name": "cra", "version": "0.9.42"}
    assert run_bundled("trimmed", "  0.9.42 \n") == {"name": "cra", "version": "0.9.42"}
    assert run_bundled("missing", None) == {"name": "cra", "version": "unknown"}
    assert run_bundled("empty", "") == {"name": "cra", "version": "unknown"}
    assert run_bundled("whitespace", "   \t\n") == {"name": "cra", "version": "unknown"}
    assert run_bundled("template", "__VERSION__") == {"name": "cra", "version": "unknown"}
print("MCP bridge serverInfo.version: unbundled fallback and bundled CFBundleShortVersionString passed")
