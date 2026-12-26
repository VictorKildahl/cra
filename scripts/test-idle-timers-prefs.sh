#!/bin/bash
# DarkWebsitesSetting reset deduplication and idle timer lifecycle for LiveFolderManager and SoftwareUpdater.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-idle-timers-prefs.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/IdleTimersSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" \
  -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name Sparkle \
  Tests/IdleTimersSupport/Sparkle.swift -o "$TEST_DIR/libSparkle.dylib" \
  -Xlinker -install_name -Xlinker @rpath/libSparkle.dylib \
  -emit-module-path "$TEST_DIR/Sparkle.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine -lSparkle \
  Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Persistence.swift \
  Sources/Cra/Services/CraLog.swift \
  Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/Services/ProfileLoads.swift \
  Sources/Cra/Services/DarkWebsitesSetting.swift \
  Sources/Cra/Services/TranslatedSitePrompts.swift \
  Sources/Cra/Services/LiveFolderManager.swift \
  Sources/Cra/Services/SoftwareUpdater.swift \
  Tests/Support/ManualScheduler.swift \
  Tests/IdleTimersPrefsTests.swift -o "$TEST_DIR/idle-timers-prefs-tests"
CRA_DATA_DIR="$TEST_DIR/data" "$TEST_DIR/idle-timers-prefs-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/idle-timers-prefs-tests" "$CRA_TEST_KEEP/"
