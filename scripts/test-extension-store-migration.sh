#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-extension-migration.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/ExtensionStoreSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine -Xlinker -rpath -Xlinker @executable_path \
  Sources/Cra/Services/Import/ExtensionImporter.swift Sources/Cra/Services/ExtensionStore.swift Sources/Cra/Services/ExtensionStore+Containers.swift \
  Sources/Cra/Services/UBlockOriginInstall.swift \
  Tests/ExtensionStoreSupport/AppServices.swift Tests/ExtensionStoreMigrationTests.swift \
  -o "$TEST_DIR/extension-migration-tests"
CRA_DATA_DIR="$TEST_DIR/data" "$TEST_DIR/extension-migration-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/extension-migration-tests" "$CRA_TEST_KEEP/"
