#!/bin/bash
# The import window's scrolling lists (ImportList) off screen: the first row starts below the top fade.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-import-list.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Sources/Cra/UI/Onboarding/ImportList.swift Tests/ImportListTests.swift -o "$TEST_DIR/import-list-tests"
"$TEST_DIR/import-list-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/import-list-tests" "$CRA_TEST_KEEP/"
