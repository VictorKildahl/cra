#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-mcp-agent-row.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/SidebarSide.swift \
  Packages/CraCore/Sources/CraCore/FloatingSidebarGeometry.swift \
  Packages/CraCore/Sources/CraCore/PageMargin.swift \
  Packages/CraCore/Sources/CraCore/MCPInputPlan.swift \
  Packages/CraCore/Sources/CraCore/MCPAgentPresence.swift \
  Packages/CraCore/Sources/CraCore/MCPAgents.swift \
  Packages/CraCore/Sources/CraCore/MCPProfileAccess.swift \
  Packages/CraCore/Sources/CraCore/AgentMarks.swift \
  Sources/Cra/UI/Settings/SettingsKit.swift \
  Sources/Cra/UI/Settings/AnsweredAgentRow.swift \
  Tests/MCPAgentRowTests.swift -o "$TEST_DIR/mcp-agent-row-tests"
"$TEST_DIR/mcp-agent-row-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-agent-row-tests" "$CRA_TEST_KEEP/"
