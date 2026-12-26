#!/bin/bash
# NativeMessagingHosts link filtering (dangling symlinks, non-files, KnownNativeHosts fallback)
# and recordImport/relink serialization on relinkQueue.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-native-messaging-hosts.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/data" "$TEST_DIR/home"
source scripts/harness-cracore.sh
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 -parse-as-library ${extra_flags//$'\n'/ }"
xcrun swiftc "${swift_flags[@]}" \
  "${CRACORE[@]}" \
  Sources/Cra/Services/Scheduler.swift \
  Tests/Support/ManualScheduler.swift \
  Sources/Cra/Services/NativeMessagingHosts.swift \
  Tests/NativeMessagingHostsTests.swift \
  -o "$TEST_DIR/native-messaging-hosts-tests"
CRA_DATA_DIR="$TEST_DIR/data" CFFIXED_USER_HOME="$TEST_DIR/home" HOME="$TEST_DIR/home" \
  "$TEST_DIR/native-messaging-hosts-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/native-messaging-hosts-tests" "$CRA_TEST_KEEP/"
