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
