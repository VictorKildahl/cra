#!/bin/bash
# Settings ▸ Sync through CloudKit (#1670): CloudSyncMirror moving whole bundles between two Macs' mirror folders through
# the in-memory transport (no CloudKit, no entitlement). CloudKitSyncTransport is compiled with it, so the real
# transport keeps building without the CloudKit entitlement; nothing here creates one. The iPhone's side of the zone
# (iOS/Cra/Spaces, #2814) is compiled in too: it reads what the Mac writes, and the Mac what it writes.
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
  iOS/Cra/Spaces/CloudSidebarZone.swift iOS/Cra/Spaces/SidebarBundle.swift \
  Tests/CloudSyncMirrorTests.swift \
  -o "$TEST_DIR/cloud-sync-tests"

# The wiring: SettingsSyncService keeping "Sync with iCloud" in the mirror, on a manual clock, rounds through the same
# in-memory zone (Tests/CloudSyncServiceTests.swift).
xcrun swiftc "${swift_flags[@]}" "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Import/*.swift \
  Sources/Cra/Services/SidebarStore.swift Sources/Cra/Services/SidebarIntegrity.swift Sources/Cra/Services/Persistence.swift \
  Sources/Cra/Services/SettingsSyncService.swift Sources/Cra/Services/CloudSyncMirror.swift Sources/Cra/Services/CloudSyncTransport.swift \
  Sources/Cra/Services/EaselFolder.swift Sources/Cra/Services/BundleDirectory.swift \
  Sources/Cra/Services/FaviconCache.swift Sources/Cra/Services/SafeStorage.swift Sources/Cra/App/EngineFramework.swift \
  Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/App/AppComposition.swift Sources/Cra/App/FeatureFlags.swift \
  iOS/Cra/Spaces/CloudSidebarZone.swift iOS/Cra/Spaces/SidebarBundle.swift \
  Tests/Support/ManualScheduler.swift Tests/CloudSyncServiceTests.swift -o "$TEST_DIR/cloud-sync-service-tests"
"$TEST_DIR/cloud-sync-service-tests"
"$TEST_DIR/cloud-sync-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/cloud-sync-tests" "$TEST_DIR/cloud-sync-service-tests" "$CRA_TEST_KEEP/"
