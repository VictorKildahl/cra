#!/bin/bash
# Decisions pulled out of the window controllers (extension clicks, DevTools toggle, feature flags).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-policy-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 -parse-as-library ${extra_flags//$'\n'/ }"
xcrun swiftc "${swift_flags[@]}" "${CRACORE[@]}" \
  Sources/Cra/UI/Windows/ExtensionLaunch.swift Sources/Cra/Services/DevToolsToggle.swift Sources/Cra/App/FeatureFlags.swift \
  Sources/Cra/App/AppDelegate+Handoff.swift Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/Services/MediaFolderScan.swift Sources/Cra/Services/FolderWatch.swift Sources/Cra/Services/FileCopy.swift Sources/Cra/UI/Windows/SidebarWheel.swift \
  Sources/Cra/Services/CopyURL+Pasteboard.swift Sources/Cra/UI/Windows/PageContextMenuFocus.swift \
  Tests/Support/ManualScheduler.swift Tests/PolicyTests.swift -o "$TEST_DIR/policy-tests"
"$TEST_DIR/policy-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/policy-tests" "$CRA_TEST_KEEP/"
