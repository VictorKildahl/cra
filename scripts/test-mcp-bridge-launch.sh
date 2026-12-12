#!/bin/bash
# `Cra --mcp` reaches main inside an agent's sandbox (Tests/MCPBridgeLaunchTests.swift, crash-mcp-bridge-sandboxed-launch).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-mcp-launch-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 -parse-as-library ${extra_flags//$'\n'/ }"
xcrun swiftc "${swift_flags[@]}" \
  Packages/CraCore/Sources/CraCore/DataFolderPath.swift Tests/MCPBridgeLaunchTests.swift -o "$TEST_DIR/mcp-bridge-launch-tests"
"$TEST_DIR/mcp-bridge-launch-tests" "$PWD"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-bridge-launch-tests" "$CRA_TEST_KEEP/"
