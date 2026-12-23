#!/bin/bash
# Max ▸ Notify Me: the production service and notifier, with a manual clock, a scripted site and a scripted model.
# --real also asks the Mac's own model (needs Apple Intelligence) to judge recorded page changes and prints its score,
# then the score on Tests/PageWatchHeldOutCases.swift's cases (written apart from the recorded ones; never fails).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-page-watch.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
SUPPORT=(Sources/Cra/Perf/Perf.swift Sources/Cra/Services/Persistence.swift Sources/Cra/Services/CraLog.swift
         Sources/Cra/Services/Scheduler.swift Sources/Cra/Services/PageWatchService.swift)
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" "${SUPPORT[@]}" Sources/Cra/Services/PageWatchNotifier.swift Sources/Cra/Services/SystemNotificationCenter.swift \
  Tests/Support/ManualScheduler.swift \
  Tests/PageWatchServiceTests.swift -o "$TEST_DIR/page-watch-tests"
"$TEST_DIR/page-watch-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/page-watch-tests" "$CRA_TEST_KEEP/"
if [ "${1:-}" = "--real" ]; then
  HELD_OUT=Tests/PageWatchHeldOutCases.swift
  if [ ! -f "$HELD_OUT" ]; then
    HELD_OUT="$TEST_DIR/PageWatchHeldOutCases.swift"
    echo 'extension PageWatchModelTests { static let heldOutCases: [Case] = [] }' > "$HELD_OUT"
  fi
  xcrun swiftc -swift-version 5 -parse-as-library \
    "${CRACORE[@]}" "${SUPPORT[@]}" Sources/Cra/Services/PageWatchModel.swift Sources/Cra/Services/LanguageModelFailure.swift \
    Tests/PageWatchModelTests.swift "$HELD_OUT" -o "$TEST_DIR/page-watch-model-tests"
  "$TEST_DIR/page-watch-model-tests"
fi
