#!/bin/bash
# Tests concurrency and lock safety in scripts/fetch-sparkle.sh:
#   1. Two parallel fetches on an empty directory serialize so only one downloads and neither deletes the other's files.
#   2. A subsequent fetch reuses the completed download without hitting the server.
#   3. A lock whose holder was killed (kill -9, so no cleanup ran) doesn't block the next fetch.
#   4. A lock that is still held fails after CRA_SPARKLE_LOCK_TIMEOUT with a clear error instead of hanging forever.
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

# 3. A killed holder: its lock file stays behind (lockf -k), but the kernel lock ended with the process.
DEST_STALE="$DIR/stale/sparkle"
mkdir -p "$DIR/stale"
lockf -k "$DIR/stale/.sparkle.lock" sleep 60 &
HOLDER=$!
until [ -e "$DIR/stale/.sparkle.lock" ]; do sleep 0.05; done
pkill -9 -P "$HOLDER" || true
kill -9 "$HOLDER" 2>/dev/null || true
wait "$HOLDER" 2>/dev/null || true
CRA_SPARKLE_DIR="$DEST_STALE" CRA_SPARKLE_LOCK_TIMEOUT=5 scripts/fetch-sparkle.sh >/dev/null ||
  { echo "FAIL: a killed holder's lock blocked the fetch" >&2; exit 1; }
[ -f "$DEST_STALE/VERSION" ] || { echo "FAIL: fetch after a killed holder left no Sparkle" >&2; exit 1; }
echo "ok: a killed holder's lock doesn't block the next fetch"

# 4. Bounded wait: a live holder makes the fetch fail with a clear error instead of hanging.
DEST_BUSY="$DIR/busy/sparkle"
mkdir -p "$DIR/busy"
lockf -k "$DIR/busy/.sparkle.lock" sleep 60 &
HOLDER=$!
until [ -e "$DIR/busy/.sparkle.lock" ]; do sleep 0.05; done
if CRA_SPARKLE_DIR="$DEST_BUSY" CRA_SPARKLE_LOCK_TIMEOUT=1 scripts/fetch-sparkle.sh >/dev/null 2>"$DIR/busy.err"; then
  echo "FAIL: expected timeout when lock is held by live process" >&2
  exit 1
fi
pkill -9 -P "$HOLDER" || true
kill -9 "$HOLDER" 2>/dev/null || true
grep -q "Timed out" "$DIR/busy.err" || { echo "FAIL: expected clear timeout message, got: $(cat "$DIR/busy.err")" >&2; exit 1; }
[ ! -e "$DEST_BUSY/VERSION" ] || { echo "FAIL: fetched while another fetch held the lock" >&2; exit 1; }
echo "ok: live lock fails cleanly after bounded timeout"
