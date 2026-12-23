#!/bin/bash
# MCP REPL host: compiles the real CraPluginHost (--mcp-repl, sandboxed JavaScriptCore) and exercises
# MCPReplProcess + CraCore REPL runtime invariants (async IPC, sandbox, timeout/memory kill, kqueue, admission).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-mcp-repl-host.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
# Helper intentionally omits coverage instrumentation flags because `--mcp-repl` enters `sandbox_init("(version 1)(deny default)")`,
# which blocks `.profraw` file writes; CraCore (`MCPRepl*`) and the harness receive `CRA_TEST_SWIFTC_FLAGS`.
xcrun swiftc -swift-version 5 Sources/CraPluginHost/main.swift -framework JavaScriptCore -o "$TEST_DIR/CraPluginHost"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Tests/MCPReplHostTests.swift -o "$TEST_DIR/mcp-repl-host-tests"
"$TEST_DIR/mcp-repl-host-tests" "$TEST_DIR/CraPluginHost"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-repl-host-tests" "$CRA_TEST_KEEP/"
