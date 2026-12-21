#!/bin/bash
# The Site Control Center's certificate sheet (#90): macOS's real sheet on real offscreen windows, no Chromium. A chain
# the sheet can't list opens none (crash-certificate-sheet-unreadable).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d /tmp/cra-certificate-window-tests.XXXXXX)"
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Sources/Cra/UI/Windows/CertificateWindow.swift Tests/CertificateWindowTests.swift \
  -o "$TEST_DIR/certificate-window-tests"
"$TEST_DIR/certificate-window-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/certificate-window-tests" "$CRA_TEST_KEEP/"
