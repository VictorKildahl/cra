#!/bin/bash
# Measures one session of a Cra build on a local bench page (docs/speed.md), in a background copy
# with its own data folder, from outside the app. Two launches:
#   idle:    memory (phys_footprint over the process tree) at 1, 10 and 20 tabs, 3 minutes after the
#            20th ("settled"), and 30 s after closing back to 1; idle CPU and wakeups at 1 and 20 tabs.
#            No HitchMonitor here: its 4 ms ping alone is ~250 wakeups/s.
#   latency: new tab -> first contentful paint, tab switch -> shown (visibilitychange, then 2
#            requestAnimationFrame), each timed from the command's HitchMonitor mark.
#   procs:   20 tabs, then each process's footprint and --type (procs.txt), and again a minute later
#            (procs-later.txt: the GPU process lets go of hidden tabs' frames in between).
#   heap-switch: the heap workload with HitchMonitor enabled for 40 command-to-frame samples.
#                Compare CPU separately in heap mode because the monitor wakes every 4 ms.
#   heap: ten tabs with transient JS allocations. Compare the early footprint with the one after a minute.
#         Check result.jsonl for CPU time and marks.jsonl for state and switch completion.
#   launch:  start -> "launch: opened" in cra.log, and three new windows, each -> its first page's first
#            contentful paint (timed from the newWindow command's HitchMonitor mark).
#
#   scripts/perf/bench.sh build/Cra.app build/perf/<label>
#   MODES="idle latency" (default; also procs, launch)  IDLE=<seconds> (default 30)  BENCH_ENV="K=V ..." (passed to Cra)
#   BENCH_ARGS="--disable-features=X,Y" (Chromium switches on Cra's command line; Cra appends its own)
#
# BENCH_JS_FLAGS="--max-semi-space-size=8 --concurrent-marking-max-worker-num=2" keeps the V8 flags in one argument.
# Compare builds with scripts/perf/rounds.sh (interleaved), read with scripts/perf/report.py.
# Traps: test copies open on CRA_TEST_SCREEN; a display asleep or showing another Space gives their
# windows no frames, so `caffeinate -d` and a screen that is on. A switch never shown counts as
# missing in report.py's "switch n": rerun then.
set -uo pipefail
APP="$1"; ROOT_OUT="$2"; IDLE="${IDLE:-30}"
B="$(cd "$(dirname "$0")" && pwd)"
TOOLS="$B/../../build/perf"
mkdir -p "$TOOLS"
[ "$TOOLS/fp" -nt "$B/fp.swift" ] || xcrun swiftc -O "$B/fp.swift" -o "$TOOLS/fp" || exit 1
FP="$TOOLS/fp"

run() {
  local MODE="$1" OUT="$ROOT_OUT/$1"
  rm -rf "$OUT"; mkdir -p "$OUT"; : > "$OUT/marks.jsonl"; : > "$OUT/result.jsonl"
  local DATA; DATA="$(cd "$(mktemp -d /tmp/cra-bench.XXXXXX)" && pwd -P)"
  echo '{"hasSeenImportPrompt": true, "toolbarDefaultMigrated": true, "showToolbar": false, "disabledDefaultDeveloperHosts": ["127.0.0.1"]}' > "$DATA/settings.json"
  python3 -I -u "$B/server.py" "$B/pages" 0 "$OUT/marks.jsonl" > "$OUT/port" 2>"$OUT/server.err" &
  local SRV=$! PORT=""
  for _ in $(seq 50); do PORT=$(head -1 "$OUT/port"); [ -n "$PORT" ] && break; sleep 0.1; done
  local PAGE="http://127.0.0.1:$PORT/bench.html" CMD="$OUT/commands" HITCH=""
  : > "$CMD"
  [ "$MODE" = heap-switch ] || [ "$MODE" = latency ] || [ "$MODE" = launch ] && HITCH="$OUT/hitch.log"
  python3 -I -c 'import time; print(time.time() * 1000)' > "$OUT/t0"
  set -- ${BENCH_ARGS:-}
  if [ "${BENCH_JS_FLAGS+x}" = x ]; then set -- "$@" "--js-flags=$BENCH_JS_FLAGS"; fi
  env CRA_DATA_DIR="$DATA" CRA_COMMAND_FILE="$CMD" CRA_HITCH_LOG="$HITCH" CRA_TEST_BACKGROUND=1 ${BENCH_ENV:-} \
    "$APP/Contents/MacOS/Cra" -ApplePersistenceIgnoreState YES --disable-backgrounding-occluded-windows --mute-audio "$@" \
    > "$OUT/stdout.log" 2>&1 &
  local PID=$!
  for _ in $(seq 150); do grep -q "pid $PID reads commands" "$DATA"/cra*.log 2>/dev/null && break; sleep 0.2; done
  python3 -I -c 'import time; print(time.time() - time.clock_gettime(time.CLOCK_UPTIME_RAW))' > "$OUT/clock-offset"
  send() { printf '%s\n' "$1" >> "$CMD"; }
  snap() { echo "{\"at\":\"$1\",\"t\":$(python3 -I -c 'import time;print(time.time())'),\"m\":$("$FP" $PID)}" >> "$OUT/result.jsonl"; }
  if [ "$MODE" = idle ]; then
    send "cra://open?url=$PAGE?n=1"; sleep 30; snap mem1
    snap idle1-start; sleep "$IDLE"; snap idle1-end
    for i in $(seq 2 10); do send "cra://open?url=$PAGE?n=$i"; sleep 1.5; done; sleep 10; snap mem10
    for i in $(seq 11 20); do send "cra://open?url=$PAGE?n=$i"; sleep 1.5; done; sleep 15; snap mem20
    snap idle20-start; sleep "$IDLE"; snap idle20-end
    sleep 150; snap mem20settled; "$B/procs.sh" "$FP" $PID > "$OUT/procs20.txt"
    for i in $(seq 1 19); do send "cra://action/closeTab"; sleep 0.4; done; sleep 30; snap memback1
  elif [ "$MODE" = heap ] || [ "$MODE" = heap-switch ]; then
    for i in $(seq 1 10); do
      send "cra://open?url=$PAGE?n=heap-$i"
      sleep 1
      # A tab hidden before first paint can defer all its work until the switch back.
      for _ in $(seq 30); do
        grep -F '"kind": "fcp"' "$OUT/marks.jsonl" | grep -Fq "\"heap-$i\"" && break
        sleep 0.1
      done
    done
    sleep 3; snap loaded
    sleep 10; snap early
    sleep 50; snap settled
    local switches=10
    [ "$MODE" = heap-switch ] && switches=40
    for i in $(seq 1 "$switches"); do send "cra://action/nextTab"; sleep 0.4; done
    sleep 1
  elif [ "$MODE" = procs ]; then
    for i in $(seq 1 20); do send "cra://open?url=$PAGE?n=$i"; sleep 1.5; done; sleep 20
    "$B/procs.sh" "$FP" $PID > "$OUT/procs.txt"
    R=$(awk '/--type=renderer/ {print $4; exit}' "$OUT/procs.txt"); [ -n "$R" ] && vmmap --summary "$R" > "$OUT/renderer-vmmap.txt" 2>/dev/null
    send "cra://debug?freezingState=1"; sleep 60
    "$B/procs.sh" "$FP" $PID > "$OUT/procs-later.txt"
  elif [ "$MODE" = launch ]; then
    send "cra://open?url=$PAGE?n=1"; sleep 5
    for w in 1 2 3; do send "cra://action/newWindow"; send "cra://open?url=$PAGE?n=w$w"; sleep 4; done
  else
    send "cra://open?url=$PAGE?n=1"; sleep 5
    for i in $(seq 2 20); do send "cra://open?url=$PAGE?n=$i"; sleep 1.5; done; sleep 5
    for i in $(seq 1 16); do send "cra://action/nextTab"; sleep 1.2; done
    sleep 2
  fi
  send "cra://debug?quit=1"; for _ in $(seq 100); do kill -0 $PID 2>/dev/null || break; sleep 0.2; done
  kill -KILL $PID 2>/dev/null; kill $SRV 2>/dev/null; wait $SRV 2>/dev/null
  cp "$DATA"/cra*.log "$OUT/" 2>/dev/null; rm -rf "$DATA"
}
for m in ${MODES:-idle latency}; do
  run "$m"
  if [ "$m" = heap ] || [ "$m" = heap-switch ]; then
    python3 -I - "$ROOT_OUT/$m/marks.jsonl" "$ROOT_OUT/$m/result.jsonl" "$m" <<'PYTHON' || exit 1
import json, statistics, sys
from collections import Counter
from pathlib import Path
from math import ceil
with open(sys.argv[1]) as f:
    events = [json.loads(line) for line in f]
def pages(kind):
    return Counter((e["n"], e["token"]) for e in events if e["kind"] == kind)
created = pages("created")
if sum(created.values()) != 10 or {n for n, _ in created} != {f"heap-{i}" for i in range(1, 11)}:
    sys.exit("heap: a page failed to load or reloaded")
switch_test = sys.argv[3] == "heap-switch"
for kind in ("fcp", "ok", "visible", "shown"):
    expected = created if kind == "fcp" or not switch_test else Counter({key: 4 for key in created})
    if pages(kind) != expected:
        sys.exit(f"heap: incomplete or repeated {kind} marks")
with open(sys.argv[2]) as f:
    samples = {row["at"]: row["m"] for row in map(json.loads, f)}
if max(e["t"] for e in events if e["kind"] == "fcp") >= min(e["t"] for e in events if e["kind"] == "visible"):
    sys.exit("heap: first paint delayed until tab switching")
for stage in ("loaded", "early", "settled"):
    sample = samples[stage]
    renderer = sum(v for k, v in sample["kindsCpuNs"].items() if k == "renderer" or "Renderer" in k)
    print(f"{stage}: {sample['fpMB']:.1f} MiB, cumulative CPU {sample['cpuNs']/1e9:.3f} s, renderer {renderer/1e9:.3f} s")
for start, end in (("created", "fcp"), ("visible", "shown")):
    times = []
    for _, token in created:
        starts = sorted(e["t"] for e in events if e["kind"] == start and e["token"] == token)
        ends = sorted(e["t"] for e in events if e["kind"] == end and e["token"] == token)
        times.extend(b - a for a, b in zip(starts, ends))
    print(f"{start} to {end}: median {statistics.median(times):.1f} ms, max {max(times):.1f} ms")
if switch_test:
    root = Path(sys.argv[1]).parent
    offset = float((root / "clock-offset").read_text())
    commands = [(float(line.split()[0]) + offset) * 1000 for line in (root / "hitch.log").read_text().splitlines()
                if " mark " in line and "nextTab" in line]
    frames = sorted(e["t"] for e in events if e["kind"] == "shown")
    if len(commands) != len(frames) or any(not a <= b < c for a, b, c in zip(commands, frames, commands[1:] + [float("inf")])):
        sys.exit("heap-switch: missing or overlapping switches")
    delays = sorted(b - a for a, b in zip(commands, frames))
    print(f"command to shown: median {statistics.median(delays):.1f} ms, p95 {delays[ceil(.95 * len(delays)) - 1]:.1f} ms")
PYTHON
  fi
done
echo "done $ROOT_OUT"
