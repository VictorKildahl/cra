#!/bin/bash
# Production sidebar lifecycle and shared hit geometry; no Chromium/profile/input events.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-sidebar-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Sources/Cra/UI/Windows/FloatingSidebar.swift Sources/Cra/UI/Windows/InWindowPanel.swift Sources/Cra/App/FeatureFlags.swift Sources/Cra/UI/Windows/FloatingSidebarGround.swift Sources/Cra/UI/WindowColourProbe.swift Sources/Cra/UI/Windows/FullScreenTitleBarBacking.swift Sources/Cra/UI/Windows/WindowLights.swift Sources/Cra/UI/Windows/ChromiumWindowCorners.swift Sources/Cra/UI/LayerCorners.swift Sources/Cra/UI/ReduceTransparency.swift Sources/Cra/UI/PointerHover.swift Sources/Cra/UI/ResizeHandleView.swift \
  Tests/FloatingSidebarTests.swift \
  -o "$TEST_DIR/sidebar-tests"
CRA_FLAGS=sidebar=panels "$TEST_DIR/sidebar-tests"
# Again with the sidebar drawn in the browser window instead of its panels (#1927).
CRA_FLAGS=sidebar=window "$TEST_DIR/sidebar-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/sidebar-tests" "$CRA_TEST_KEEP/"
