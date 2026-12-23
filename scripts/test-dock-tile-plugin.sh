#!/bin/bash
# The Dock tile plug-in's choice of picture (Sources/CraDockTile, GitHub #1399), compiled beside CraCore's decision, and
# the pictures a build ships in Contents/Resources/app-icons: the committed ones, and one that
# scripts/compile-layered-app-icons.sh draws for each layered pick without one (scripts/test-layered-app-icons.sh checks
# that it does).
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d "${TMPDIR:-/tmp}/cra-dock-tile.XXXXXX")"
trap 'rm -rf "$T"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/AppIconComposition.swift Packages/CraCore/Sources/CraCore/AppIconBundle.swift \
  Packages/CraCore/Sources/CraCore/L10n*.swift Sources/CraDockTile/CraDockTilePlugIn.swift Tests/DockTilePlugInTests.swift \
  -o "$T/dock-tile-plugin-tests"
pictures=()
for f in resources/app-icons/*.png; do pictures+=("$(basename "$f" .png)"); done
pictures+=($(python3 scripts/make-layered-app-icons.py --list))
"$T/dock-tile-plugin-tests" "${pictures[@]}"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/AppIconComposition.swift Packages/CraCore/Sources/CraCore/AppIconBundle.swift \
  Sources/Cra/Services/AppIconManager.swift Packages/CraCore/Sources/CraCore/L10n*.swift Sources/Cra/Services/ChromiumDockTile.swift \
  Tests/AppIconDockImageTests.swift \
  -o "$T/app-icon-dock-image-tests"
"$T/app-icon-dock-image-tests" resources/app-icons/candy.png
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$T/dock-tile-plugin-tests" "$T/app-icon-dock-image-tests" "$CRA_TEST_KEEP/"
