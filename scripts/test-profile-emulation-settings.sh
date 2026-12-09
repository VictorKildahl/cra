#!/bin/bash
# Compile the real emulation applier against a deterministic bridge; no Chromium or renderer.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-emulation-settings-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraCEF \
  Tests/BrowserManagerSupport/CraCEF.swift -o "$TEST_DIR/libCraCEF.dylib" -Xlinker -install_name -Xlinker @rpath/libCraCEF.dylib \
  -emit-module-path "$TEST_DIR/CraCEF.swiftmodule"
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -I "$TEST_DIR" -L "$TEST_DIR" -lCraCEF \
  -Xlinker -rpath -Xlinker @executable_path \
  "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/ProfileEmulationSettings.swift Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Persistence.swift \
  Tests/ProfileEmulationSettingsTests.swift -o "$TEST_DIR/emulation-settings-tests"
CRA_DATA_DIR="$TEST_DIR/data" "$TEST_DIR/emulation-settings-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/emulation-settings-tests" "$CRA_TEST_KEEP/"
