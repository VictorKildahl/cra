#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-mcp-transport.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library $CRA_TEST_SWIFTC_FLAGS \
  Packages/CraCore/Sources/CraCore/MCPInputPlan.swift \
  Packages/CraCore/Sources/CraCore/MCPError.swift \
  Packages/CraCore/Sources/CraCore/MCPInputOutcome.swift \
  Packages/CraCore/Sources/CraCore/MCPScreenshot.swift \
  Packages/CraCore/Sources/CraCore/MCPStyles.swift \
  Packages/CraCore/Sources/CraCore/BrowserHeaders.swift \
  Packages/CraCore/Sources/CraCore/BrowserHeadersDNR.swift \
  Packages/CraCore/Sources/CraCore/MCPMock.swift \
  Packages/CraCore/Sources/CraCore/MCPSnapshot.swift \
  Packages/CraCore/Sources/CraCore/MCPSnapshotDiff.swift \
  Packages/CraCore/Sources/CraCore/MCPEventWait.swift \
  Packages/CraCore/Sources/CraCore/MCPProtocol.swift \
  Packages/CraCore/Sources/CraCore/MCPHandoff.swift \
  Packages/CraCore/Sources/CraCore/MCPRepl.swift \
  Packages/CraCore/Sources/CraCore/MCPReplProcess.swift \
  Packages/CraCore/Sources/CraCore/MCPLines.swift \
  Packages/CraCore/Sources/CraCore/MCPWriteBacklog.swift \
  Packages/CraCore/Sources/CraCore/MCPCommandLine.swift \
  Packages/CraCore/Sources/CraCore/MCPCommandLineCompact.swift \
  Packages/CraCore/Sources/CraCore/MCPCommandLineInstall.swift \
  Packages/CraCore/Sources/CraCore/MCPSessionKeeper.swift \
  Packages/CraCore/Sources/CraCore/DateComparison.swift \
  Packages/CraCore/Sources/CraCore/MCPAgentSetup.swift \
  Sources/Cra/Services/MCPCommandLineSetup.swift \
  Packages/CraCore/Sources/CraCore/MCPViewport.swift \
  Packages/CraCore/Sources/CraCore/MCPAgentLaunch.swift \
  Packages/CraCore/Sources/CraCore/MCPOnDemand.swift \
  Packages/CraCore/Sources/CraCore/MCPSession.swift \
  Packages/CraCore/Sources/CraCore/MCPAgents.swift \
  Packages/CraCore/Sources/CraCore/MCPAgentPresence.swift \
  Packages/CraCore/Sources/CraCore/MCPProfileAccess.swift \
  Packages/CraCore/Sources/CraCore/AgentMarks.swift Packages/CraCore/Sources/CraCore/L10n*.swift \
  Packages/CraCore/Sources/CraCore/MCPCleanProfile.swift \
  Packages/CraCore/Sources/CraCore/ProcessExit.swift \
  Sources/Cra/Services/MCPListener.swift Sources/Cra/Services/MCPConnection.swift Sources/Cra/Services/MCPClientChannel.swift Tests/MCPTransportTests.swift -o "$TEST_DIR/mcp-tests"
"$TEST_DIR/mcp-tests"
python3 Tests/mcp_bridge_test.py "$TEST_DIR/mcp-tests"
python3 Tests/mcp_cli_test.py "$TEST_DIR/mcp-tests"
[ -z "$CRA_TEST_KEEP" ] || cp "$TEST_DIR/mcp-tests" "$CRA_TEST_KEEP/"
