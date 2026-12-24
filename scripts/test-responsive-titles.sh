#!/bin/bash
# Responsive tab titles off-by-default gating and lifecycle, without Chromium or visible windows.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-responsive-titles.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/ResponsiveTitle.swift Packages/CraCore/Sources/CraCore/UnspacedScript.swift \
  Packages/CraCore/Sources/CraCore/TabRowTrailing.swift \
  Sources/Cra/Services/ResponsiveTitles.swift \
  Tests/ResponsiveTitlesTests.swift \
  -o "$TEST_DIR/responsive-titles-tests"
"$TEST_DIR/responsive-titles-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/responsive-titles-tests" "$CRA_TEST_KEEP/"
