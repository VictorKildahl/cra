#!/bin/bash
# Compile production LiveCalendarClient.swift + HiddenPage against the deterministic CraEngine double.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-live-calendar-tests.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/BrowserManagerSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  -Xlinker -rpath -Xlinker @executable_path \
  Packages/CraCore/Sources/CraCore/DateComparison.swift \
  Packages/CraCore/Sources/CraCore/CalendarPreview.swift Packages/CraCore/Sources/CraCore/L10n*.swift \
  Packages/CraCore/Sources/CraCore/DataFolderPath.swift \
  Packages/CraCore/Sources/CraCore/Perf/*.swift \
  Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Persistence.swift \
  Packages/CraCore/Sources/CraCore/TabContainer.swift \
  Sources/Cra/Services/CraLog.swift \
  Sources/Cra/Services/LiveCalendarClient.swift \
  Tests/LiveCalendarLifecycleTests.swift -o "$TEST_DIR/live-calendar-tests"
CRA_DATA_DIR="$TEST_DIR/data" "$TEST_DIR/live-calendar-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/live-calendar-tests" "$CRA_TEST_KEEP/"
