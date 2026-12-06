#!/bin/bash
# Tests concurrency and lock safety in scripts/fetch-sparkle.sh:
#   1. Two parallel fetches on an empty directory serialize so only one downloads and neither deletes the other's files.
#   2. A subsequent fetch reuses the completed download without hitting the server.
#   3. A stale lock left by a dead process is recovered automatically.
#   4. An active lock fails after CRA_SPARKLE_LOCK_TIMEOUT with a clear error instead of hanging forever.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR="$(mktemp -d /tmp/cra-fetch-sparkle.XXXXXX)"
SERVER_PID=""
cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null && wait "$SERVER_PID" 2>/dev/null || true
  rm -rf "$DIR"
}
trap cleanup EXIT

# Build a minimal Sparkle-shaped tar.xz fixture.
STAGE="$DIR/stage"
mkdir -p "$STAGE/Sparkle.framework" "$STAGE/bin"
echo "framework" > "$STAGE/Sparkle.framework/Sparkle"
echo "tool" > "$STAGE/bin/sign_update"
echo "MIT" > "$STAGE/LICENSE"
TARBALL="$DIR/Sparkle.tar.xz"
tar -cJf "$TARBALL" -C "$STAGE" Sparkle.framework bin LICENSE
SHA="$(shasum -a 256 "$TARBALL" | awk '{print $1}')"

# Local HTTP server that delays slightly (0.4s) and counts requests so concurrent callers genuinely overlap.
PORT_FILE="$DIR/port"
COUNT_FILE="$DIR/count"
echo 0 > "$COUNT_FILE"
python3 - "$TARBALL" "$PORT_FILE" "$COUNT_FILE" <<'PY' &
import http.server, socketserver, sys, time
tarball, port_file, count_file = sys.argv[1:4]
data = open(tarball, "rb").read()

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(count_file, "r+") as f:
            n = int(f.read().strip() or "0") + 1
            f.seek(0); f.write(str(n)); f.truncate()
        time.sleep(0.4)
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args):
        pass

with socketserver.ThreadingTCPServer(("127.0.0.1", 0), Handler) as srv:
    open(port_file, "w").write(str(srv.server_address[1]))
    srv.serve_forever()
PY
SERVER_PID=$!
for _ in $(seq 50); do [ -s "$PORT_FILE" ] && break; sleep 0.05; done
PORT="$(cat "$PORT_FILE")"
export CRA_SPARKLE_URL="http://127.0.0.1:$PORT/Sparkle.tar.xz"
export CRA_SPARKLE_SHA256="$SHA"

# 1. Parallel fetches on a fresh directory: both succeed, only 1 HTTP download occurs.
DEST="$DIR/vendor/sparkle"
CRA_SPARKLE_DIR="$DEST" scripts/fetch-sparkle.sh >/dev/null &
P1=$!
CRA_SPARKLE_DIR="$DEST" scripts/fetch-sparkle.sh >/dev/null &
P2=$!
wait "$P1"
wait "$P2"
[ "$(cat "$COUNT_FILE")" = "1" ] || { echo "FAIL: expected 1 download, got $(cat "$COUNT_FILE")" >&2; exit 1; }
[ -f "$DEST/Sparkle.framework/Sparkle" ] && [ -f "$DEST/bin/sign_update" ] && [ -f "$DEST/VERSION" ] ||
  { echo "FAIL: missing extracted Sparkle files" >&2; exit 1; }
echo "ok: concurrent fetches serialize into a single download"

# 2. Reuse of completed download: no additional HTTP request.
CRA_SPARKLE_DIR="$DEST" scripts/fetch-sparkle.sh >/dev/null
[ "$(cat "$COUNT_FILE")" = "1" ] || { echo "FAIL: completed download was not reused" >&2; exit 1; }
echo "ok: completed download is reused"

# 3. Stale lock recovery: dead PID in lock dir is cleaned up and fetch succeeds.
DEST_STALE="$DIR/stale/sparkle"
mkdir -p "$DIR/stale/.sparkle.lock"
echo "999999" > "$DIR/stale/.sparkle.lock/pid"
CRA_SPARKLE_DIR="$DEST_STALE" scripts/fetch-sparkle.sh >/dev/null
[ -f "$DEST_STALE/VERSION" ] || { echo "FAIL: stale lock was not recovered" >&2; exit 1; }
[ ! -d "$DIR/stale/.sparkle.lock" ] || { echo "FAIL: lock dir left behind after fetch" >&2; exit 1; }
echo "ok: stale lock from dead process is recovered"

# 4. Bounded wait: live PID holding lock causes clean timeout error instead of hanging.
DEST_BUSY="$DIR/busy/sparkle"
mkdir -p "$DIR/busy/.sparkle.lock"
echo "$$" > "$DIR/busy/.sparkle.lock/pid"
if CRA_SPARKLE_DIR="$DEST_BUSY" CRA_SPARKLE_LOCK_TIMEOUT=1 scripts/fetch-sparkle.sh >/dev/null 2>"$DIR/busy.err"; then
  echo "FAIL: expected timeout when lock is held by live process" >&2
  exit 1
fi
grep -q "Timed out" "$DIR/busy.err" || { echo "FAIL: expected clear timeout message, got: $(cat "$DIR/busy.err")" >&2; exit 1; }
echo "ok: live lock fails cleanly after bounded timeout"
