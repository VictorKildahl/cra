#!/bin/bash
# MCP agent installer atomic write: compiles the real Sources/Cra/Services/MCPAgentInstaller.swift
# with a narrow filesystem observer dylib to verify permissions are set before rename (no 0o644
# exposure window), symlinks and existing modes are preserved, and failed writes clean up temp files.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/cra-mcp-agent-installer.XXXXXX")" && pwd -P)"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh

mkdir -p "$TEST_DIR/home"
clang -dynamiclib -O2 -Wall -Wextra -Werror \
  Tests/MCPAgentInstallerSupport/Observer.c \
  -o "$TEST_DIR/observer.dylib"

xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Sources/Cra/Services/MCPAgentInstaller.swift \
  Tests/MCPAgentInstallerTests.swift \
  -o "$TEST_DIR/mcp-agent-installer-tests"

CRA_AGENT_CONFIG_HOME="$TEST_DIR/home" \
CRA_TEST_FS_PREFIX="$TEST_DIR/home/" \
CRA_TEST_FS_LOG="$TEST_DIR/fs.log" \
CRA_TEST_FS_FAULT="$TEST_DIR/fs.fault" \
DYLD_INSERT_LIBRARIES="$TEST_DIR/observer.dylib${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}" \
  "$TEST_DIR/mcp-agent-installer-tests"

[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/mcp-agent-installer-tests" "$CRA_TEST_KEEP/"
