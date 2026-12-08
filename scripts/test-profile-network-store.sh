#!/bin/bash
# Profile network persistence and proxy Keychain cleanup on a throwaway data folder; no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-profile-network-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 -parse-as-library ${extra_flags//$'\n'/ }"
xcrun swiftc "${swift_flags[@]}" "${CRACORE[@]}" \
  Sources/Cra/Perf/Perf.swift Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Persistence.swift \
  Sources/Cra/Services/ProfileProxyStatus.swift Sources/Cra/Services/KeychainProxyCredentials.swift \
  Sources/Cra/Services/ProfileNetworkStore.swift Tests/ProfileNetworkStoreTests.swift -o "$TEST_DIR/profile-network-tests"
"$TEST_DIR/profile-network-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/profile-network-tests" "$CRA_TEST_KEEP/"
