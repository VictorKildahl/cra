#!/bin/bash
# Settings ▸ Sync through CloudKit (#1670): CloudSyncMirror moving whole bundles between two Macs' mirror folders through
# the in-memory transport (no CloudKit, no entitlement). CloudKitSyncTransport is compiled with it, so the real
# transport keeps building without the CloudKit entitlement; nothing here creates one.
set -euo pipefail
cd "$(dirname "$0")/.."

TEST_DIR="$(mktemp -d /tmp/cra-cloud-sync-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT

source scripts/harness-cracore.sh
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 -parse-as-library ${extra_flags//$'\n'/ }"
xcrun swiftc "${swift_flags[@]}" "${CRACORE[@]}" \
  Sources/Cra/Services/CloudSyncTransport.swift \
  Sources/Cra/Services/CloudSyncMirror.swift \
  Sources/Cra/Services/CloudKitSyncTransport.swift \
  Tests/CloudSyncMirrorTests.swift \
  -o "$TEST_DIR/cloud-sync-tests"
"$TEST_DIR/cloud-sync-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/cloud-sync-tests" "$CRA_TEST_KEEP/"
