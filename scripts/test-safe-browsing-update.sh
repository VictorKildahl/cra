#!/bin/bash
# When the first Safe Browsing list update after a launch goes out (Sources/CraEngine/CraSafeBrowsingUpdate.h, built into
# Chrome's framework by engine/chromium/patches/safe-browsing-launch-update.patch), called from Swift (#1444).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-safe-browsing-update.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  -import-objc-header Sources/CraEngine/CraSafeBrowsingUpdate.h \
  Tests/SafeBrowsingUpdateTests.swift -o "$TEST_DIR/safe-browsing-update-tests"
"$TEST_DIR/safe-browsing-update-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/safe-browsing-update-tests" "$CRA_TEST_KEEP/"
