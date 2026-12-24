#!/bin/bash
# The cached shadow of a main window, rendered offscreen with each appearance and scale.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-drawn-shadow.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" Sources/Cra/UI/Windows/DrawnWindowShadow.swift Tests/DrawnWindowShadowTests.swift \
  -o "$TEST_DIR/drawn-window-shadow-tests"
"$TEST_DIR/drawn-window-shadow-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/drawn-window-shadow-tests" "$CRA_TEST_KEEP/"
