#!/bin/bash
# MCPInput cleanup releases the exact mouse button that was pressed (right/middle/left) and clears held state on
# release and cleanup. Compiles production Sources/Cra/Services/MCPInput.swift against a recording CraBrowser stub.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-mcp-input.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-object -parse-as-library -module-name CraEngine \
  Tests/MCPInputSupport/CraEngine.swift -emit-module-path "$TEST_DIR/CraEngine.swiftmodule" -o "$TEST_DIR/CraEngine.o"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} "${CRACORE[@]}" -I "$TEST_DIR" \
  "$TEST_DIR/CraEngine.o" Sources/Cra/Services/MCPInput.swift Tests/MCPInputSupport/AppServices.swift Tests/MCPInputTests.swift \
  -o "$TEST_DIR/mcp-input-tests"
"$TEST_DIR/mcp-input-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-input-tests" "$CRA_TEST_KEEP/"
