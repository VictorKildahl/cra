#!/bin/bash
# The engine's page host window becomes a strip near its Cra window's top left without fighting the host's own layout
# (crash-page-host-layout-loop, #346, #1711): the real PageHostWindows on offscreen windows, no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-page-host-windows.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/PageHostWindowsSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" \
  -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun clang -c -fobjc-arc Tests/PageHostWindowsSupport/CatchException.m -o "$TEST_DIR/catch.o"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  -import-objc-header Tests/PageHostWindowsSupport/CatchException.h "$TEST_DIR/catch.o" \
  Sources/Cra/UI/Windows/PageHostWindows.swift \
  Tests/PageHostWindowsTests.swift -o "$TEST_DIR/page-host-windows-tests"
"$TEST_DIR/page-host-windows-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/page-host-windows-tests" "$CRA_TEST_KEEP/"
