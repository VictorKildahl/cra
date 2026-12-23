#!/bin/bash
# A sidebar name on whole pixels on a 1x screen where macOS smears it (#2374): SidebarLabel in a real window, no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-sidebar-label.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Sources/Cra/UI/Sidebar/List/SidebarLabel.swift Tests/SidebarLabelTests.swift \
  -o "$TEST_DIR/sidebar-label-tests"
"$TEST_DIR/sidebar-label-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/sidebar-label-tests" "$CRA_TEST_KEEP/"
