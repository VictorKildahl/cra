#!/bin/bash
# Crash reports name the Objective-C exception that stopped Cra (crash-window-layout-exception): AppKit's
# _crashOnException: wrapped, a real view throwing in layout in a child process, no crash report left behind.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-exception-diagnostics-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun clang -c -fobjc-arc -I Sources/CraEngine/include Sources/CraEngine/ExceptionDiagnostics.m -o "$TEST_DIR/diagnostics.o"
xcrun swiftc -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -import-objc-header Sources/CraEngine/include/CraEngine.h \
  "$TEST_DIR/diagnostics.o" Tests/ExceptionDiagnosticsTests.swift \
  -o "$TEST_DIR/exception-diagnostics-tests"
"$TEST_DIR/exception-diagnostics-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/exception-diagnostics-tests" "$CRA_TEST_KEEP/"
