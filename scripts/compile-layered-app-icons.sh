#!/bin/bash
# Builds the icons Settings ▸ Icon composes from a mark and a background, every pair but Segments on sand (Cra.app's own
# icon), from the Icon Composer icons scripts/make-layered-app-icons.py writes. GitHub #1399. Into <out>:
#   <id>.prefPane  one bundle each that holds nothing but the icon's catalog (Assets.car) and an Info.plist naming it
#                  in CFBundleIconName, for macOS 26 and later
#   <id>.png       the icon as macOS draws it, 512 px on Apple's grid, for macOS 14 and 15, which can't draw the
#                  bundle; only for the ids without a committed picture in resources/app-icons
#   <id>-glass.png the same drawing for the ids that have a committed picture, which Settings ▸ Icon's tiles show on
#                  macOS 26 in place of it (the committed Midnight, Mono and Violet are flat)
#   scripts/compile-layered-app-icons.sh <out dir>
# macOS 26 draws an Icon Composer icon in the icon style picked in System Settings ▸ Appearance (Default, Dark, Clear,
# Tinted), glass included, only as a bundle's own icon: a picture the app hands the Dock stays as drawn. So each picked
# icon gets a bundle of its own, and the app (AppIconManager) and the Dock tile plug-in (CraDockTile) ask macOS for that
# bundle's icon with NSWorkspace.icon(forFile:). The extension is what makes macOS read the bundle's icon: it does for
# .app (only with an executable, else it badges the icon), .appex and .prefPane, and gives .bundle and .plugin a
# generic one. .prefPane needs no executable and nothing loads it from Cra.app's Resources (System Settings only reads
# the PreferencePanes folders).
# Like scripts/compile-app-icon.sh, on Xcode 26 this builds copies without the icons' macOS 27 features, and a release
# (CRA_RELEASE=1) refuses to.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: scripts/compile-layered-app-icons.sh <out dir>}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cra-layered-icons.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

XCODE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$(xcode-select -p)/../version.plist" 2>/dev/null || true)"
STRIP=0
if [ "${XCODE%%.*}" -lt 27 ] 2>/dev/null; then
  if [ "${CRA_RELEASE:-}" = 1 ]; then
    echo "compile-layered-app-icons.sh: a release needs Xcode 27 (this is Xcode $XCODE): it renders the icons' macOS 27 features" >&2
    exit 1
  fi
  echo "compile-layered-app-icons.sh: Xcode $XCODE can't read the icons' macOS 27 features; this build's icons go without them" >&2
  STRIP=1
fi
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"

python3 scripts/make-layered-app-icons.py "$TMP/icons" > /dev/null
if [ "$STRIP" = 1 ]; then
  for icon in "$TMP/icons"/*.icon; do scripts/icon-without-macos27-features.py "$icon/icon.json"; done
fi

compile() {
  local icon="$1" name id bundle digest
  name="$(basename "$icon" .icon)"
  id="${name#AppIcon-}"
  bundle="$OUT/$id.prefPane"
  rm -rf "$bundle"
  mkdir -p "$bundle/Contents/Resources" "$TMP/$id"
  # actool finds the icon by its file name, which is what CFBundleIconName names. Both tools report a file they can't
  # open on stdout with a zero exit: the output is checked instead.
  xcrun --sdk macosx actool "$icon" --compile "$TMP/$id" --app-icon "$name" \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-partial-info-plist "$TMP/$id.plist" --errors --warnings > /dev/null
  [ -s "$TMP/$id/Assets.car" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$TMP/$id.plist" 2>/dev/null)" = "$name" ] ||
    { echo "compile-layered-app-icons.sh: actool made no $name catalog" >&2; return 1; }
  cp "$TMP/$id/Assets.car" "$bundle/Contents/Resources/Assets.car"
  # macOS caches a bundle's icon by its identifier and path, so a changed icon gets a new identifier: an updated Cra
  # would otherwise show the icon it had before.
  digest="$(find "$icon" -type f | sort | while IFS= read -r f; do cat "$f"; done | shasum | cut -c1-12)"
  cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dk.kildahl.cra.app-icon.$id.$digest</string>
  <key>CFBundleIconName</key><string>$name</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
</dict>
</plist>
PLIST
  echo "$bundle"
}

# The pictures are the icon as macOS draws it in the Dock, as scripts/compile-app-icon.sh draws Segments'. On a Mac that
# can't draw app icons here (no login session) they come from ictool, flatter, with a warning.
picture() {
  local icon="$1" id out
  id="$(basename "$icon" .icon)"
  id="${id#AppIcon-}"
  out="$OUT/$id.png"
  [ -e "resources/app-icons/$id.png" ] && out="$OUT/$id-glass.png"
  if ! scripts/render-icon-as-macos.sh "$icon" "$out" 512 2> "$TMP/$id.render.log"; then
    echo "compile-layered-app-icons.sh: macOS couldn't draw $id ($(tr '\n' ' ' < "$TMP/$id.render.log")); its picture comes from ictool, flatter than the Dock" >&2
    "$ICTOOL" "$icon" --export-image --output-file "$TMP/$id.full.png" --platform macOS --rendition Default \
      --width 512 --height 512 --scale 1 > /dev/null
    [ -s "$TMP/$id.full.png" ] || { echo "compile-layered-app-icons.sh: ictool rendered nothing from $id" >&2; return 1; }
    sips -z 412 412 "$TMP/$id.full.png" --out "$TMP/$id.tile.png" > /dev/null
    sips -p 512 512 "$TMP/$id.tile.png" --out "$out" > /dev/null
  fi
  echo "$out"
}

# Some 60 tool runs that each wait on a server or LaunchServices more than they compute, so several at once; all at
# once, with CraCore's other icon tests running beside them, a render now and then drew nothing. Each render registers
# an app of its own id and path, so parallel renders can't take each other's icon.
failed=0
pids=()
settle() {
  local pid
  for pid in ${pids[@]+"${pids[@]}"}; do wait "$pid" || failed=1; done
  pids=()
}
for icon in "$TMP/icons"/*.icon; do
  compile "$icon" &
  pids+=($!)
  picture "$icon" &
  pids+=($!)
  [ "${#pids[@]}" -lt 16 ] || settle
done
settle
exit "$failed"
