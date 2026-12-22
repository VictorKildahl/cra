#!/bin/bash
# Does Cra grow the longer it is open? One background copy goes through the same round of ordinary use over and over
# (tabs opened, browsed in, switched and closed, the command bar, the sidebar, the Library, a second window, a Little
# Window, spaces), comes back to one tab each time, and its memory is read there, from outside the app.
#
#   scripts/perf/soak.sh build/Cra.app build/perf/<label>
#   ROUNDS=<n> (default 30)  EVERY=<rounds between readings> (default 5)  REST=<seconds before a reading> (default 20)
#   IDLE=<seconds> (default 60) of quiet measured at the end, after 45 s for what waits to be written
#   SEED=<folder>  files its data folder starts with, for a profile the size of a real one (a big history.json)
#   PARTS="tabs bar sidebar windows spaces" (default: all) finds which part grows
#
# soak.jsonl has a line per reading: the round, the main process's own footprint and the whole tree's (fp.swift), and
# last a quiet stretch's CPU and wakeups. The first readings warm caches up: compare the slope after round 10
# (soak.py prints it). The footprint counts compressed memory, so a busy Mac changes the pace, not the slope.
set -uo pipefail
APP="$1"; OUT="$2"; ROUNDS="${ROUNDS:-30}"; EVERY="${EVERY:-5}"; REST="${REST:-20}"; IDLE="${IDLE:-60}"
PARTS=" ${PARTS:-tabs bar sidebar windows spaces} "
B="$(cd "$(dirname "$0")" && pwd)"
TOOLS="$B/../../build/perf"
mkdir -p "$TOOLS"
[ "$TOOLS/fp" -nt "$B/fp.swift" ] || xcrun swiftc -O "$B/fp.swift" -o "$TOOLS/fp" || exit 1
rm -rf "$OUT"; mkdir -p "$OUT"; : > "$OUT/commands"; : > "$OUT/soak.jsonl"
DATA="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/cra-soak.XXXXXX")" && pwd -P)"
echo '{"hasSeenImportPrompt": true, "toolbarDefaultMigrated": true, "disabledDefaultDeveloperHosts": ["127.0.0.1"]}' > "$DATA/settings.json"
[ -z "${SEED:-}" ] || cp -R "$SEED"/. "$DATA/"
python3 -I -u "$B/server.py" "$B/pages" 0 "$OUT/marks.jsonl" > "$OUT/port" 2>"$OUT/server.err" &
SRV=$!; PORT=""
for _ in $(seq 100); do PORT=$(head -1 "$OUT/port"); [ -n "$PORT" ] && break; sleep 0.1; done
PAGE="http://127.0.0.1:$PORT/bench.html"
env CRA_DATA_DIR="$DATA" CRA_COMMAND_FILE="$OUT/commands" CRA_TEST_BACKGROUND=1 ${BENCH_ENV:-} \
  "$APP/Contents/MacOS/Cra" -ApplePersistenceIgnoreState YES --disable-backgrounding-occluded-windows --mute-audio ${BENCH_ARGS:-} \
  > "$OUT/stdout.log" 2>&1 &
PID=$!
finish() {
  echo "cra://debug?quit=1" >> "$OUT/commands"
  for _ in $(seq 150); do kill -0 $PID 2>/dev/null || break; sleep 0.2; done
  kill -KILL $PID 2>/dev/null; kill $SRV 2>/dev/null; wait $SRV 2>/dev/null
  cp "$DATA"/cra*.log "$OUT/" 2>/dev/null; cp "$DATA/Perf/blackbox.json" "$OUT/" 2>/dev/null; rm -rf "$DATA"
}
trap finish EXIT
for _ in $(seq 600); do grep -q "pid $PID reads commands" "$DATA"/cra*.log 2>/dev/null && break; sleep 0.2; done
grep -q "pid $PID reads commands" "$DATA"/cra*.log || { echo "Cra never read its commands"; exit 1; }

do_() { printf 'cra://%s\n' "$1" >> "$OUT/commands"; sleep "${2:-0.6}"; }
has() { case "$PARTS" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
read_() {
  echo "{\"round\":$1,\"at\":\"$2\",\"t\":$(date +%s),\"self\":$("$TOOLS/fp" $PID --self),\"all\":$("$TOOLS/fp" $PID)}" >> "$OUT/soak.jsonl"
  footprint $PID > "$OUT/footprint-$1.txt" 2>/dev/null || true
}
do_ "open?url=$PAGE?n=home" 5
for r in $(seq 1 "$ROUNDS"); do
  if has tabs; then
    for i in 1 2 3 4 5; do do_ "open?url=$PAGE?r=$r-$i" 1.2; done
    for i in 1 2 3; do do_ "debug?cdp=Page.navigate&params={\"url\":\"$PAGE?r=$r-nav-$i\"}" 0.8; done
    for i in 1 2 3 4 5 6; do do_ action/previousTab 0.4; done
    do_ action/addSplitView; do_ action/closeTab
    for i in 1 2 3 4 5; do do_ action/nextTab 0.2; do_ action/closeTab 0.5; done
  fi
  if has bar; then for i in 1 2 3; do do_ action/newTab 0.5; do_ action/newTab 0.5; done; fi
  if has sidebar; then
    do_ action/toggleSidebar; do_ action/toggleSidebar; do_ action/openLibrary 1; do_ action/openLibrary 1
    do_ action/appearanceDark; do_ action/appearanceLight
  fi
  if has windows; then
    do_ action/newWindow 1.5; do_ "open?url=$PAGE?r=$r-win" 1.2; do_ action/closeWindow 1
    do_ action/newLittleWindow 1.2; do_ action/closeLittleWindows 1
  fi
  if has spaces; then do_ action/nextSpace; do_ action/previousSpace; fi
  # Every round ends as it began: what a closed window left in Today goes, and one page is open.
  do_ action/clearToday 1; do_ "open?url=$PAGE?n=home" 1.5
  kill -0 $PID 2>/dev/null || { echo "Cra ended in round $r"; exit 1; }
  if [ $((r % EVERY)) = 0 ]; then sleep "$REST"; read_ "$r" round; fi
done
sleep 45; read_ "$ROUNDS" idle-start; sleep "$IDLE"; read_ "$ROUNDS" idle-end
echo "done $OUT"
