#!/bin/bash
# Puts the pinch helper (Sources/CraPinchHelper, #2400) in an app bundle, unsigned: scripts/build.sh and scripts/dev.sh sign it.
#   scripts/pinch-helper.sh <built CraPinchHelper> <Cra.app> <version> <build>
set -euo pipefail
cd "$(dirname "$0")/.."
HELPER="$2/Contents/Helpers/CraPinchHelper.app"
mkdir -p "$HELPER/Contents/MacOS"
cp "$1" "$HELPER/Contents/MacOS/CraPinchHelper"
sed -e "s/__VERSION__/$3/" -e "s/__BUILD__/$4/" resources/PinchHelper-Info.plist > "$HELPER/Contents/Info.plist"
