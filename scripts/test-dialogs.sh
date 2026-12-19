#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp/}cra-dialog-tests.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
# Carry the harness coverage and sanitizer modes through both compilers.
swift_flags=(-swift-version 5 -parse-as-library)
clang_flags=(-fobjc-arc)
for flag in ${CRA_TEST_SWIFTC_FLAGS:-}; do
  swift_flags+=("$flag")
  case "$flag" in
    -profile-generate) clang_flags+=(-fprofile-instr-generate) ;;
    -profile-coverage-mapping) clang_flags+=(-fcoverage-mapping) ;;
    -sanitize=*) clang_flags+=("-f${flag#-}") ;;
  esac
done
xcrun swiftc "${swift_flags[@]}" \
  "${CRACORE[@]}" \
  Sources/Cra/UI/Colors.swift Sources/Cra/UI/BrandMark.swift \
  Sources/Cra/UI/Windows/DialogComponents.swift Sources/Cra/UI/Windows/AppDialog.swift Sources/Cra/UI/Windows/DialogClick.swift \
  Sources/Cra/Services/Scheduler.swift Sources/Cra/Services/ExtensionInstallPrompts.swift Sources/Cra/Services/PasswordSavePrompts.swift Tests/Support/ManualScheduler.swift \
  Tests/DialogTests.swift -o "$TEST_DIR/dialog-tests"
"$TEST_DIR/dialog-tests"
xcrun clang++ -std=c++17 "${clang_flags[@]}" -Iengine/chromium -framework AppKit \
  engine/chromium/cra/page_dialog_sheet.mm Tests/PageDialogSheetTests.mm -o "$TEST_DIR/page-dialog-sheet-tests"
"$TEST_DIR/page-dialog-sheet-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/dialog-tests" "$TEST_DIR/page-dialog-sheet-tests" "$CRA_TEST_KEEP/"
