#!/bin/bash
# `Cra --mcp` reaches main inside an agent's sandbox (Tests/MCPBridgeLaunchTests.swift, crash-mcp-bridge-sandboxed-launch).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-mcp-launch-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Tests/MCPBridgeLaunchTests.swift -o "$TEST_DIR/mcp-bridge-launch-tests"
"$TEST_DIR/mcp-bridge-launch-tests" "$PWD"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-bridge-launch-tests" "$CRA_TEST_KEEP/"
