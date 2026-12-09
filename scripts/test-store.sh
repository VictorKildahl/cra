#!/bin/bash
# The production store, AppComposition and importers on a manual clock; no CEF or AppKit windows.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-store-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Import/*.swift \
  Sources/Cra/Services/SidebarStore.swift Sources/Cra/Services/SidebarIntegrity.swift Sources/Cra/Services/Persistence.swift \
  Sources/Cra/Services/ProfileNetworkStore.swift Sources/Cra/Services/KeychainProxyCredentials.swift Sources/Cra/Services/ProfileProxyStatus.swift \
  Sources/Cra/Services/SettingsSyncService.swift Sources/Cra/Services/EaselFolder.swift Sources/Cra/Services/BundleDirectory.swift \
  Tests/Support/LegacyLiveFolderResults.swift Sources/Cra/Services/FaviconCache.swift Sources/Cra/Services/SafeStorage.swift Sources/Cra/App/EngineFramework.swift \
  Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/App/AppComposition.swift Sources/Cra/App/FeatureFlags.swift \
  Tests/Support/ManualScheduler.swift Tests/StoreTests.swift -o "$TEST_DIR/store-tests"
# The slowest tests (StoreTests.apart) run in processes of their own, at the same time as the rest, which run as
# REST processes of every REST-th test (one process took ~10 s for them, 7 Dec 2026).
REST=4
parts=()
for r in $(seq 1 $REST); do parts+=("--rest $r/$REST"); done
for p in $("$TEST_DIR/store-tests" --parts); do parts+=("--part $p"); done
pids=()
for k in "${!parts[@]}"; do
  # shellcheck disable=SC2086 # "--rest k/n" and "--part <name>" are two words each
  "$TEST_DIR/store-tests" ${parts[$k]} >"$TEST_DIR/part-$k.log" 2>&1 & pids+=($!)
done
failed=0
for k in "${!parts[@]}"; do
  wait "${pids[$k]}" || failed=1
  cat "$TEST_DIR/part-$k.log"
done
[ "$failed" = 0 ]
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/store-tests" "$CRA_TEST_KEEP/"
