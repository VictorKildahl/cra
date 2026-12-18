#!/bin/bash
# Docked child windows answer accessibility as parts of their parent window (#391); real
# offscreen windows, no Chromium, no accessibility permission, no input events.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-docked-ax-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
# The attach with AppKit's exceptions caught (crash-child-window-attach-exception) is Objective-C: Swift can't catch.
xcrun clang -c -fobjc-arc -I Sources/CraEngine/include Sources/CraEngine/ChildWindowAttach.m -o "$TEST_DIR/attach.o"
xcrun swiftc -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} -import-objc-header Sources/CraEngine/include/CraEngine.h \
  "$TEST_DIR/attach.o" Sources/Cra/UI/Windows/DockedWindowAccessibility.swift \
  Packages/CraCore/Sources/CraCore/WindowManagers.swift \
  Tests/DockedWindowAccessibilityTests.swift \
  -o "$TEST_DIR/docked-ax-tests"
"$TEST_DIR/docked-ax-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/docked-ax-tests" "$CRA_TEST_KEEP/"
