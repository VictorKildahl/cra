"""Exercise the production stdio bridge against a local Unix peer, without Chromium."""
import json
import pathlib
import socket
import subprocess
import sys
import tempfile
import threading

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
