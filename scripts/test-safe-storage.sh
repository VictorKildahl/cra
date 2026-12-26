#!/bin/bash
# SafeStorage migration: marker write failure handling, complete SQLite reads,
# WITHOUT ROWID / virtual / view tables, identifier quoting, and rollback.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-safe-storage.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/data" "$TEST_DIR/home"
source scripts/harness-cracore.sh
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 -parse-as-library ${extra_flags//$'\n'/ }"
xcrun swiftc "${swift_flags[@]}" \
  "${CRACORE[@]}" \
  Sources/Cra/Services/Import/CredentialImport.swift \
  Sources/Cra/Services/SafeStorage.swift \
  Sources/Cra/App/EngineFramework.swift \
  Tests/SafeStorageTests.swift \
  -o "$TEST_DIR/safe-storage-tests"
CRA_DATA_DIR="$TEST_DIR/data" CFFIXED_USER_HOME="$TEST_DIR/home" HOME="$TEST_DIR/home" \
  "$TEST_DIR/safe-storage-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/safe-storage-tests" "$CRA_TEST_KEEP/"
