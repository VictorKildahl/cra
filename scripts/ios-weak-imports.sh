#!/bin/bash
# scripts/check-weak-imports.sh on every binary of an iPhone Cra.app (the app and its extensions). Only a device build
# shows the back-deployed Date <= / >= calls; a simulator Debug build doesn't. scripts/ios-testflight.sh runs it on the
# archive, CI on an unsigned Release device build, so a call is caught on push rather than at upload.
#   scripts/ios-weak-imports.sh <path/to/Cra.app>
set -euo pipefail

app="${1:?usage: scripts/ios-weak-imports.sh <path/to/Cra.app>}"
binaries=("$app/$(plutil -extract CFBundleExecutable raw "$app/Info.plist")")
for extension in "$app"/PlugIns/*.appex; do
  [ -d "$extension" ] && binaries+=("$extension/$(plutil -extract CFBundleExecutable raw "$extension/Info.plist")")
done
exec "$(dirname "$0")/check-weak-imports.sh" "${binaries[@]}"
