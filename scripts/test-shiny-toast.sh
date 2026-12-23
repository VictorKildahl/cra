#!/bin/bash
# The toast's own layers (ShinyToast) in a window that is never ordered in: cut by a narrow window, its text ends in "…"
# before its buttons; whole again in a wide one, its text drawn as before. No Chromium or visible window.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-shiny-toast.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" Sources/Cra/UI/Windows/ShinyToast.swift Sources/Cra/Services/TestGesture.swift Sources/Cra/UI/Windows/InWindowPanel.swift Sources/Cra/UI/ReduceMotion.swift \
  Tests/ShinyToastTests.swift -o "$TEST_DIR/shiny-toast-tests"
"$TEST_DIR/shiny-toast-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/shiny-toast-tests" "$CRA_TEST_KEEP/"
