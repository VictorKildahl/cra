#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-filter-group.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/SidebarSide.swift \
  Packages/CraCore/Sources/CraCore/FloatingSidebarGeometry.swift Packages/CraCore/Sources/CraCore/WindowCorners.swift Packages/CraCore/Sources/CraCore/PageMargin.swift Packages/CraCore/Sources/CraCore/CornerRoundness.swift Packages/CraCore/Sources/CraCore/SettingsRowLayout.swift Packages/CraCore/Sources/CraCore/SettingsRowFit.swift Packages/CraCore/Sources/CraCore/SettingsTabBarLook.swift Sources/Cra/UI/Settings/SettingsKit.swift Packages/CraCore/Sources/CraCore/L10n*.swift Sources/Cra/UI/Settings/FilterListGroupCard.swift \
  Tests/FilterListGroupCardTests.swift -o "$TEST_DIR/filter-group-tests"
"$TEST_DIR/filter-group-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/filter-group-tests" "$CRA_TEST_KEEP/"
