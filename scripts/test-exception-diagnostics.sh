#!/bin/bash
# Crash reports name the Objective-C exception that stopped Cra (crash-window-layout-exception): AppKit's
# _crashOnException: wrapped, a real view throwing in layout in a child process, no crash report left behind.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-exception-diagnostics-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
TESTS="$TEST_DIR/exception-diagnostics-tests"
xcrun clang -c -fobjc-arc -I Sources/CraEngine/include Sources/CraEngine/ExceptionDiagnostics.m -o "$TEST_DIR/diagnostics.o"
xcrun swiftc -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -import-objc-header Sources/CraEngine/include/CraEngine.h \
  "$TEST_DIR/diagnostics.o" Tests/ExceptionDiagnosticsTests.swift \
  -o "$TESTS"
# The run gets a name of its own, as a copy. macOS keys its crash-report quota on the process name and not on the
# files on disk: once a name has had 25 reports it keeps none more ("the limit of 25 logs has been reached"), and
# deleting the .ips files gives nothing back. The harness crashes a child on purpose and deletes the report it read,
# so under one name every green run spent a slot and gave nothing back, and after 25 runs the harness failed in place
# of its skip. The name macOS counts is the one the harness runs as (CommandLine.arguments[0]), so the copy is what
# needs it: -o keeps the name the compile cache keys on (scripts/harness-cache/xcrun).
RUN="$TEST_DIR/exception-diagnostics-tests-$$"
cp "$TESTS" "$RUN"
"$RUN"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TESTS" "$CRA_TEST_KEEP/"
