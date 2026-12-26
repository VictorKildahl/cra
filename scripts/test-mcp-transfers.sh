#!/bin/bash
# MCPTransfers error detail, >64 MiB failure handling, and ownedDownloadBrowser timeout/settling recovery.
# Compiles production Sources/Cra/Services/MCPTransfers.swift against narrow CraBrowser/AppPaths stand-ins.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-mcp-transfers.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-object -parse-as-library -module-name CraEngine \
  Tests/MCPTransfersSupport/CraEngine.swift \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule" \
  -o "$TEST_DIR/CraEngine.o"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" -I "$TEST_DIR" \
  "$TEST_DIR/CraEngine.o" \
  Sources/Cra/Services/MCPTransfers.swift \
  Tests/MCPTransfersSupport/AppServices.swift \
  Tests/MCPTransfersTests.swift \
  -o "$TEST_DIR/mcp-transfers-tests"
"$TEST_DIR/mcp-transfers-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-transfers-tests" "$CRA_TEST_KEEP/"
