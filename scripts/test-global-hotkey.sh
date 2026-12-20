#!/bin/bash
# Cra's global shortcut (Open Little Window from any app) with Chrome's global-shortcut handler installed after it
# (crash-global-hotkey-chrome-listener): real Carbon handlers and the event dispatcher, no Chromium.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-global-hotkey.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/KeyChord.swift \
  Packages/CraCore/Sources/CraCore/GlobalShortcut.swift \
  Sources/Cra/Services/GlobalHotkey.swift \
  Sources/Cra/Services/KeyboardLayoutCharacters.swift \
  Tests/GlobalHotkeyTests.swift \
  -o "$TEST_DIR/global-hotkey-tests"
"$TEST_DIR/global-hotkey-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/global-hotkey-tests" "$CRA_TEST_KEEP/"
