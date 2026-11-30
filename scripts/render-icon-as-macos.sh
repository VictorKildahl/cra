#!/bin/bash
# Draws an Icon Composer icon as macOS draws an app's icon (Finder, the Dock): compiles it with actool into a throwaway
# app, asks macOS for that app's icon and writes it as a PNG, <size> px with the icon on Apple's grid (the tile 824 of
# 1024, centred). Icon Composer's own renderer (ictool) draws the same file flatter, without the glass shine macOS
# gives each layer, so pictures of Cra's icon made with it didn't look like the Dock (Victor, 30 Nov 2026).
#   scripts/render-icon-as-macos.sh <icon dir> <out.png> [size]
# Default (light) look only: the Dark, Clear and Tinted looks follow the system's setting, which a script can't pick.
set -euo pipefail
ICON="${1:?usage: scripts/render-icon-as-macos.sh <icon dir> <out.png> [size]}"
OUT="${2:?usage: scripts/render-icon-as-macos.sh <icon dir> <out.png> [size]}"
SIZE="${3:-1024}"
ICON="$(cd "$ICON" && pwd)"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cra-icon-render.XXXXXX")"
# A unique app id and path per run: macOS caches an app's icon by both.
ID="dk.kildahl.cra.icon-render.$$.$RANDOM"
APP="$TMP/IconRender.app"
trap '"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# actool finds the icon by its file name.
cp -R "$ICON" "$TMP/AppIcon.icon"
xcrun --sdk macosx actool "$TMP/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --target-device mac --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$TMP/partial.plist" --errors > /dev/null
[ -s "$APP/Contents/Resources/Assets.car" ] || { echo "render-icon-as-macos.sh: actool made no catalog from $ICON" >&2; exit 1; }
# An app without a binary macOS can run gets the "can't open" badge on its icon.
printf 'int main(void) { return 0; }\n' > "$TMP/main.c"
xcrun clang -arch "$(uname -m)" -mmacosx-version-min=14.0 -o "$APP/Contents/MacOS/IconRender" "$TMP/main.c"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>IconRender</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force -s - "$APP" 2> /dev/null
"$LSREGISTER" -f "$APP"

swift - "$APP" "$OUT" "$SIZE" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let size = Int(args[3])!
let icon = NSWorkspace.shared.icon(forFile: args[1])
icon.size = NSSize(width: size, height: size)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high
icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
SWIFT
[ -s "$OUT" ] || { echo "render-icon-as-macos.sh: macOS drew nothing for $ICON" >&2; exit 1; }
