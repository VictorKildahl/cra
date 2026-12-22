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
# The two that run `sample` go one after the other: side by side on a loaded CI runner, the two `sample`s took over
# 15 s and theFirstSlowPassGetsAStack failed with no stack in 4 of 8 runs (7 Dec 2026).
SAMPLES="aHangIsWrittenWhileItLastsWithItsStack theFirstSlowPassGetsAStack"
names=()
while IFS= read -r name; do
  names+=("$name")
  # In braces: without them only the echo went to the background, so the tests ran one after another and the first
  # to fail ended the script (set -e) before it printed anything (9 Dec 2026).
  case " $SAMPLES " in *" $name "*) ;; *) { "$TEST_DIR/perf-tests" "$name" > "$TEST_DIR/$name.log" 2>&1; echo $? > "$TEST_DIR/$name.rc"; } & ;; esac
done < <("$TEST_DIR/perf-tests" --list)
for name in $SAMPLES; do
  # Matched in the shell, not down a pipe: `printf … | grep -q` lost the race under `set -o pipefail` when grep found
  # the name and left before printf had written the rest, so the pipeline failed on the broken pipe and a perf test
  # that is listed was reported as missing (two runs of scripts/test.sh, 21 Dec 2026).
  case " ${names[*]} " in *" $name "*) ;; *) echo "no perf test $name to run one at a time"; exit 1 ;; esac
done
( set +e; for name in $SAMPLES; do "$TEST_DIR/perf-tests" "$name" > "$TEST_DIR/$name.log" 2>&1; echo $? > "$TEST_DIR/$name.rc"; done ) &
wait
failed=0 checks=0
for name in "${names[@]}"; do
  if [ "$(cat "$TEST_DIR/$name.rc" 2>/dev/null)" = 0 ]; then
    checks=$((checks + $(sed -n 's/^Perf recorder: \([0-9]*\) checks passed$/\1/p' "$TEST_DIR/$name.log")))
  else
    echo "== $name"; cat "$TEST_DIR/$name.log"; failed=1
  fi
done
[ "$failed" -eq 0 ] || exit 1
[ "${#names[@]}" -ge 12 ] || { echo "only ${#names[@]} perf tests listed"; exit 1; }
echo "Perf recorder: $checks checks passed (${#names[@]} tests side by side, the two with sample one after the other)"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/perf-tests" "$CRA_TEST_KEEP/"
