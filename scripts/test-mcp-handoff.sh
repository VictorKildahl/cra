#!/bin/bash
# MCP handoff service lifecycle: compiles the real Sources/Cra/Services/MCPServer+Handoff.swift
# against narrow stand-ins and a continuation-gated BrowserHeadersService (no sleeps, no Chromium).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-mcp-handoff.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-object -parse-as-library -module-name CraEngine \
  Tests/MCPHandoffSupport/CraEngine.swift \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule" \
  -o "$TEST_DIR/CraEngine.o"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" -I "$TEST_DIR" \
  "$TEST_DIR/CraEngine.o" \
  Sources/Cra/Services/Scheduler.swift \
  Tests/Support/ManualScheduler.swift \
  Sources/Cra/Services/MCPClientChannel.swift \
  Sources/Cra/Services/MCPServer+Handoff.swift \
  Tests/MCPHandoffSupport/AppServices.swift \
  Tests/MCPHandoffServiceTests.swift \
  -o "$TEST_DIR/mcp-handoff-tests"
"$TEST_DIR/mcp-handoff-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-handoff-tests" "$CRA_TEST_KEEP/"
