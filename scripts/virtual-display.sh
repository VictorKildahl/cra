#!/bin/bash
# virtual-display.sh: a virtual 1728x1117 pt Retina display (a 16" MacBook Pro, the Macs the scenarios were set on) ("Cra Test Display") below the main one, for scenarios, kept
# by a background vdisplay process until it is killed (or the CI job ends). Then run scenarios on it with
#   CRA_TEST_SCREEN="Cra Test Display" scripts/scenario.sh …
# Or run a single command on an on-demand virtual display that tears down as soon as the command finishes:
#   scripts/virtual-display.sh -- scripts/scenario.sh <name>
#   scripts/virtual-display.sh stop    # stop a standalone background display
# GitHub's macOS runners have one small 1x screen: a scenario's 1200x800 window didn't fit (the page came out
# 862x657 at 1x), so the geometry the scenarios check and their 2x snapshots failed there, though Cra was right.
# Prints vdisplay's "ready <id> <origin> <size>"; exits 1 when macOS won't make the display. Its pid is in
# build/vdisplay.pid, so whoever started it can end it without touching another checkout's.
set -uo pipefail
CALLER_PWD="$PWD"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE_DIR="${CRA_VDISPLAY_STATE_DIR:-$ROOT/build}"

if [ "${1:-}" = "stop" ] && [ $# -eq 1 ]; then
  PID_FILE="$STATE_DIR/vdisplay.pid"
  if [ -f "$PID_FILE" ]; then
    PID="$(tr -d '[:space:]' < "$PID_FILE")"
    # Only a vdisplay: a pid left in the file from an older run may belong to another process by now.
    if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null && ps -p "$PID" -o command= 2>/dev/null | grep -q vdisplay; then
      kill "$PID" 2>/dev/null || true
      for _ in $(seq 1 30); do
        kill -0 "$PID" 2>/dev/null || break
        sleep 0.1
      done
      kill -0 "$PID" 2>/dev/null && kill -KILL "$PID" 2>/dev/null || true
    fi
    rm -f "$PID_FILE"
  fi
  exit 0
fi

display_args=()
cmd=()
saw_sep=0
while [ $# -gt 0 ]; do
  if [ "$saw_sep" -eq 0 ] && [ "$1" = "--" ]; then
    saw_sep=1
    shift
    continue
  fi
  if [ "$saw_sep" -eq 0 ]; then
    display_args+=("$1")
  else
    cmd+=("$1")
  fi
  shift
done

if [ "$saw_sep" -eq 1 ] && [ ${#cmd[@]} -eq 0 ]; then
  echo "usage: scripts/virtual-display.sh [width height] -- <command> [args...]" >&2
  exit 2
fi

BIN="${CRA_VDISPLAY_BIN:-$ROOT/build/vdisplay}"
if [ -z "${CRA_VDISPLAY_BIN:-}" ]; then
  mkdir -p "$ROOT/build"
  if [ ! -x "$BIN" ] || [ "$ROOT/scripts/virtual-display/vdisplay.m" -nt "$BIN" ]; then
    clang -fobjc-arc -framework Foundation -framework CoreGraphics -Wno-objc-property-no-attribute \
      "$ROOT/scripts/virtual-display/vdisplay.m" -o "$BIN" || exit 1
  fi
fi

wait_ready() {
  local pid="$1" log="$2"
  for _ in $(seq 1 300); do
    if grep -q '^ready' "$log" 2>/dev/null; then
      return 0
    fi
    if ! kill -0 "$pid" 2>/dev/null; then
      cat "$log" >&2
      return 1
    fi
    sleep 0.1
  done
  echo "virtual-display: no display after 30 s" >&2
  cat "$log" >&2
  return 1
}

if [ "$saw_sep" -eq 1 ]; then
  LOG="$(mktemp "${TMPDIR:-/tmp}/cra-vdisplay.XXXXXX")"
  VDISPLAY_PID=""
  cleanup() {
    if [ -n "$VDISPLAY_PID" ] && kill -0 "$VDISPLAY_PID" 2>/dev/null; then
      kill "$VDISPLAY_PID" 2>/dev/null || true
      wait "$VDISPLAY_PID" 2>/dev/null || true
    fi
    rm -f "$LOG"
  }
  trap cleanup EXIT INT TERM
  "$BIN" ${display_args[@]+"${display_args[@]}"} > "$LOG" 2>&1 &
  VDISPLAY_PID=$!
  wait_ready "$VDISPLAY_PID" "$LOG" || exit 1
  rc=0
  (cd "$CALLER_PWD" && CRA_TEST_SCREEN="Cra Test Display" "${cmd[@]}") || rc=$?
  exit "$rc"
fi

mkdir -p "$STATE_DIR"
LOG="$STATE_DIR/vdisplay.log"
PID_FILE="$STATE_DIR/vdisplay.pid"
nohup "$BIN" ${display_args[@]+"${display_args[@]}"} > "$LOG" 2>&1 &
PID=$!
echo "$PID" > "$PID_FILE"
if wait_ready "$PID" "$LOG"; then
  grep '^ready' "$LOG"
  exit 0
fi
rm -f "$PID_FILE"
exit 1
