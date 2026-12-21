#!/bin/bash
# The agent's cursor over the page (AgentCursor): its click-through panel leaves the window once it fades, even when
# nothing holds the cursor any more (#2213). Real AppKit windows off screen, no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-agent-cursor.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/AgentCursorSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} "${CRACORE[@]}" -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  Sources/Cra/UI/Windows/AgentFace.swift Tests/AgentCursorSupport/AppServices.swift Tests/AgentCursorTests.swift \
  -o "$TEST_DIR/agent-cursor-tests"
"$TEST_DIR/agent-cursor-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/agent-cursor-tests" "$CRA_TEST_KEEP/"
