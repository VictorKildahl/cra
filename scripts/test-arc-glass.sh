#!/bin/bash
# Arc's short-handled magnifier (ArcGlassImage): real AppKit drawing into a bitmap, without Chromium or windows.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-arc-glass.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/SidebarAddressField.swift Packages/CraCore/Sources/CraCore/L10n*.swift Sources/Cra/UI/Sidebar/ArcGlassImage.swift \
  Tests/ArcGlassImageTests.swift -o "$TEST_DIR/arc-glass-tests"
"$TEST_DIR/arc-glass-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/arc-glass-tests" "$CRA_TEST_KEEP/"
