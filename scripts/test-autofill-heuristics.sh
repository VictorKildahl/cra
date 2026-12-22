#!/bin/bash
# AppKit code suggestions and isolated form checks, off screen without Chromium or real messages.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-autofill-heuristics.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Sources/Cra/App/AutoFillHeuristics.swift Packages/CraCore/Sources/CraCore/L10n*.swift Sources/Cra/App/VerificationField.swift Tests/AutoFillHeuristicsTests.swift \
  -o "$TEST_DIR/autofill-heuristics-tests"
"$TEST_DIR/autofill-heuristics-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/autofill-heuristics-tests" "$CRA_TEST_KEEP/"
