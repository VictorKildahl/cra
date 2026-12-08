#!/bin/bash
# Fails when `Cra --mcp <socket>`, the stdio bridge agents run (docs/mcp.md, MCPConnection.bridge), can't reach main
# inside an agent's sandbox. A sandboxed agent's child may map code only from the system, not from Cra.app: when Cra
# linked Sparkle and Chrome's framework strongly, dyld refused them and aborted the bridge before main, four times in a
# row on one Mac (0.1.63, crash-mcp-bridge-sandboxed-launch). Both are weak now and the bridge needs neither. With no
# Cra to talk to, the bridge has to say so on stderr and exit 1. scripts/build.sh runs this on what it built.
#
# --stamp <file> records each binary that passed and skips one that already has, so a build with nothing changed doesn't
# launch the same Cra again (about 2 s, most of it macOS scanning the new copy). The key is the binary's bytes, this script
# and the macOS build: any other binary is launched, and one that fails is never recorded.
#
#   scripts/check-mcp-bridge-launch.sh [--stamp <file>] <binary>
set -euo pipefail

usage() { echo "usage: scripts/check-mcp-bridge-launch.sh [--stamp <file>] <binary>" >&2; exit 2; }
STAMP=""
if [ "${1:-}" = --stamp ]; then
  [ $# -ge 2 ] && [ -n "$2" ] || usage
  STAMP="$2"; shift 2
fi
[ $# -eq 1 ] || usage
if [ -n "$STAMP" ]; then
  KEY="$({ shasum -a 256 <"$1"; shasum -a 256 <"$0"; sw_vers -buildVersion; } | shasum -a 256 | cut -c1-40)"
  if grep -qxF "$KEY" "$STAMP" 2>/dev/null; then
    echo "check-mcp-bridge-launch: $(basename "$1") is unchanged since it passed"
    exit 0
  fi
fi
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
# Code from the system only, as a sandboxed agent's child gets.
cat > "$T/agent.sb" <<'SB'
(version 1)
(allow default)
(deny file-map-executable)
(allow file-map-executable (subpath "/System") (subpath "/usr/lib") (subpath "/Library/Apple"))
SB
status=0
# sandbox-exec becomes the binary, so its pid is the one a crash report names. CRA_MCP_NO_OPEN: a bridge that finds no
# Cra on its socket opens one (MCPAgentLaunch.noOpenKey), and from this sandbox that Cra came up on the user's own data
# folder; with agents off (CI) the bridge's answer was the agents-off message instead of reaching the socket.
CRA_MCP_NO_OPEN=1 sandbox-exec -f "$T/agent.sb" "$1" --mcp "$T/no-cra.sock" </dev/null >"$T/out" 2>&1 & pid=$!
wait "$pid" || status=$?
out="$(cat "$T/out")"
if [ "$status" -eq 1 ] && grep -q "Cra MCP is unavailable" <<<"$out"; then
  echo "check-mcp-bridge-launch: $(basename "$1") --mcp reaches main in a sandbox that maps only system code"
  if [ -n "$STAMP" ]; then
    mkdir -p "$(dirname "$STAMP")"
    { tail -n 15 "$STAMP" 2>/dev/null || true; echo "$KEY"; } >"$T/stamp" && mv "$T/stamp" "$STAMP"
  fi
  exit 0
fi
# The abort leaves a crash report named after the binary, which an installed Cra would offer to send: this run's goes.
reports="$HOME/Library/Logs/DiagnosticReports"
# The report, when macOS writes one, lands seconds later (and often never does): it is tidied away in the background, with
# nothing of the caller's held open, so a failed check answers at once instead of after 10 s of looking.
(
  for _ in $(seq 20); do
    found="$(grep -l "\"pid\" : $pid," "$reports/$(basename "$1")"-*.ips 2>/dev/null || true)"
    if [ -n "$found" ]; then
      while IFS= read -r report; do rm -f "$report"; done <<<"$found"
      break
    fi
    sleep 0.5
  done
) </dev/null >/dev/null 2>&1 &
echo "check-mcp-bridge-launch: $(basename "$1") --mcp didn't reach main in an agent's sandbox (exit $status):" >&2
head -3 <<<"$out" | cut -c1-300 >&2
echo "check-mcp-bridge-launch: link frameworks from Cra.app weakly (Package.swift), the bridge needs none" >&2
exit 1
