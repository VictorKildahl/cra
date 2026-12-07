#!/bin/bash
# The performance recorder (#91) on a real main run loop: stalls, hang files with a stack, the
# session marker, ownership and the recording switch. Its files go to a temporary folder.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-perf-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift Sources/Cra/Perf/MainLoopObserver.swift \
  Sources/Cra/Perf/PerfSamplers.swift Sources/Cra/Perf/PerfFiles.swift Sources/Cra/Perf/PerfRecorder.swift \
  Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Persistence.swift \
  Tests/PerfTests.swift -o "$TEST_DIR/perf-tests"
# Each test in a process of its own, all at once: they share a process's one recorder, and most of each is waiting
# (the run loop, `sample`, the watchdog), 19 s one after another, ~3.5 s side by side (7 Dec 2026).
pids=() names=()
while IFS= read -r name; do
  "$TEST_DIR/perf-tests" "$name" > "$TEST_DIR/$name.log" 2>&1 & pids+=($!); names+=("$name")
done < <("$TEST_DIR/perf-tests" --list)
failed=0 checks=0
for i in "${!pids[@]}"; do
  if wait "${pids[$i]}"; then
    checks=$((checks + $(sed -n 's/^Perf recorder: \([0-9]*\) checks passed$/\1/p' "$TEST_DIR/${names[$i]}.log")))
  else
    echo "== ${names[$i]}"; cat "$TEST_DIR/${names[$i]}.log"; failed=1
  fi
done
[ "$failed" -eq 0 ] || exit 1
[ "${#pids[@]}" -ge 12 ] || { echo "only ${#pids[@]} perf tests listed"; exit 1; }
echo "Perf recorder: $checks checks passed (${#pids[@]} tests side by side)"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/perf-tests" "$CRA_TEST_KEEP/"
