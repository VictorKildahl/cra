#!/bin/bash
# Compile the real per-profile proxy preference writer against a deterministic bridge; no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-proxy-settings-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraCEF \
  Tests/BrowserManagerSupport/CraCEF.swift -o "$TEST_DIR/libCraCEF.dylib" -Xlinker -install_name -Xlinker @rpath/libCraCEF.dylib \
  -emit-module-path "$TEST_DIR/CraCEF.swiftmodule"
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -I "$TEST_DIR" -L "$TEST_DIR" -lCraCEF \
  -Xlinker -rpath -Xlinker @executable_path \
  "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/ProfileProxySettings.swift Sources/Cra/Services/ProfileNetworkStore.swift \
  Sources/Cra/Services/KeychainProxyCredentials.swift Sources/Cra/Services/ProfileProxyStatus.swift \
  Sources/Cra/Services/ProfileLoads.swift Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Persistence.swift \
  Tests/ProfileProxySettingsSupport.swift Tests/ProfileProxySettingsTests.swift -o "$TEST_DIR/proxy-settings-tests"
CRA_DATA_DIR="$TEST_DIR/data" "$TEST_DIR/proxy-settings-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/proxy-settings-tests" "$CRA_TEST_KEEP/"
