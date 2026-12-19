#!/bin/bash
# The DevTools / side panel grab strip's resize cursor goes when the strip hides (#994): real AppKit, no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-resize-handle.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Sources/Cra/UI/DevToolsResizeHandle.swift Tests/ResizeHandleCursorTests.swift \
  -o "$TEST_DIR/resize-handle-cursor-tests"
"$TEST_DIR/resize-handle-cursor-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/resize-handle-cursor-tests" "$CRA_TEST_KEEP/"
