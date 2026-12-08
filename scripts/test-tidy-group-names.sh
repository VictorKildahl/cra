#!/bin/bash
# Max ▸ Tidy Group Names: the production service and store, with a manual clock and a controlled model.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-tidy-group-names.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
# Compile the production drop value without its unrelated AppKit preview/autoscroller (as test-tidy-titles.sh).
{ echo "import Foundation"; sed -n '/^struct SidebarListDrop:/,/^}/p' Sources/Cra/UI/Sidebar/SidebarListDrop.swift; } > "$TEST_DIR/SidebarListDrop.swift"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Import/*.swift \
  Sources/Cra/Services/SidebarStore.swift Sources/Cra/Services/SidebarIntegrity.swift Sources/Cra/Services/Persistence.swift Sources/Cra/Services/ProfileNetworkStore.swift Sources/Cra/Services/KeychainProxyCredentials.swift Sources/Cra/Services/ProfileProxyStatus.swift \
  Tests/Support/LegacyLiveFolderResults.swift Sources/Cra/Services/FaviconCache.swift Sources/Cra/Services/SafeStorage.swift Sources/Cra/App/EngineFramework.swift \
  Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/Services/TidyGroupNamesService.swift \
  Sources/Cra/Services/TidyTitlesService.swift Sources/Cra/Services/TidyTitlesModel.swift Sources/Cra/Services/TidyTabsService.swift Sources/Cra/Services/TidyTabsModel.swift \
  Sources/Cra/UI/Sidebar/List/TidyTitleLayout.swift \
  "$TEST_DIR/SidebarListDrop.swift" Sources/Cra/UI/Sidebar/List/SpaceListView+Drop.swift \
  Tests/Support/TidyTitlesServiceSupport.swift Tests/Support/ManualScheduler.swift \
  Tests/TidyGroupNamesServiceTests.swift -o "$TEST_DIR/tidy-group-names-tests"
"$TEST_DIR/tidy-group-names-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/tidy-group-names-tests" "$CRA_TEST_KEEP/"
