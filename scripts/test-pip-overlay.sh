#!/bin/bash
# Picture in Picture overlay under trackpad events: the real overlay window and view over a stand-in for Chromium's window (transparent, click-through), events routed by AppKit, no Chromium (#534, #573).
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-pip-overlay.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  Tests/PictureInPictureSupport/CraEngine.swift -o "$TEST_DIR/libCraEngine.dylib" -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library -D CRA_PIP_OVERLAY_HARNESS ${CRA_TEST_SWIFTC_FLAGS:-} "${CRACORE[@]}" -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  Sources/Cra/UI/PictureInPicture/PictureInPictureChrome.swift Sources/Cra/UI/PictureInPicture/PictureInPictureControls.swift Sources/Cra/UI/PictureInPicture/PictureInPictureCaptionsView.swift Sources/Cra/UI/PictureInPicture/PictureInPictureStripView.swift \
  Sources/Cra/UI/PictureInPicture/PictureInPicturePinchHelper.swift Sources/Cra/UI/PictureInPicture/ChromiumPictureInPictureSeal.swift Sources/Cra/Services/TestGesture.swift Sources/Cra/UI/Windows/InWindowPanel.swift \
  Tests/PictureInPictureSupport/AppServices.swift Tests/PictureInPictureOverlayTests.swift \
  -o "$TEST_DIR/pip-overlay-tests"
CRA_DATA_DIR="$TEST_DIR" "$TEST_DIR/pip-overlay-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/pip-overlay-tests" "$CRA_TEST_KEEP/"
