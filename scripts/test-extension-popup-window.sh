#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-popup-window.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/BrowserManagerSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  -Xlinker -rpath -Xlinker @executable_path \
  Sources/Cra/UI/Windows/ExtensionPopupWindow.swift Packages/CraCore/Sources/CraCore/ExtensionPopupFrame.swift Packages/CraCore/Sources/CraCore/ExtensionPopupFocus.swift Packages/CraCore/Sources/CraCore/ExtensionPopover.swift Packages/CraCore/Sources/CraCore/ExtensionPopupCorner.swift Tests/ExtensionPopupWindowTests.swift \
  -o "$TEST_DIR/popup-window-tests"
env -u CRA_DATA_DIR CRA_POPUP_TEST_DATA_DIR="$TEST_DIR" "$TEST_DIR/popup-window-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/popup-window-tests" "$CRA_TEST_KEEP/"
