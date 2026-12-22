#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-behind-window.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} Sources/Cra/UI/BehindWindowCapture.swift \
  Tests/BehindWindowCaptureTests.swift -o "$TEST_DIR/behind-window-tests"
"$TEST_DIR/behind-window-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/behind-window-tests" "$CRA_TEST_KEEP/"
