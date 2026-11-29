#!/bin/bash
# Renders resources/AppIcon.icon (the Icon Composer icon macOS 26 shows in the Dock) into
# resources/app-icons/segments-glass.png, Settings ▸ Icon's Segments tile on macOS 26: 512 px, the tile 412 px and
# centred on Apple's grid like the picker's other tiles (GitHub #865). Also the iPhone's picture of the same icon in
# App Icon and onboarding (iOS/Cra/Resources/Assets.xcassets/AppIcon-Preview.imageset): 1024 px and opaque, the
# iPhone app's own icon being this file too: iOS/Cra/Resources/AppIcon.icon is a copy this script refreshes (GitHub
# #952; actool can't export an icon through a symlink). Run it after changing AppIcon.icon.
# Needs Xcode 26 (Icon Composer's ictool).
#   scripts/render-app-icon-preview.sh
set -euo pipefail
cd "$(dirname "$0")/.."
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ICTOOL" ] || { echo "render-app-icon-preview.sh: no ictool at $ICTOOL (Xcode 26's Icon Composer)" >&2; exit 1; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$ICTOOL" "$PWD/resources/AppIcon.icon" --export-image --output-file "$TMP/full.png" --platform macOS --rendition Default \
  --width 1024 --height 1024 --scale 1 >/dev/null
sips -z 412 412 "$TMP/full.png" --out "$TMP/tile.png" >/dev/null
sips -p 512 512 "$TMP/tile.png" --out resources/app-icons/segments-glass.png >/dev/null
echo "resources/app-icons/segments-glass.png"

rm -rf iOS/Cra/Resources/AppIcon.icon
cp -R resources/AppIcon.icon iOS/Cra/Resources/AppIcon.icon
echo "iOS/Cra/Resources/AppIcon.icon"

PREVIEW=iOS/Cra/Resources/Assets.xcassets/AppIcon-Preview.imageset/icon.png
"$ICTOOL" "$PWD/resources/AppIcon.icon" --export-image --output-file "$TMP/phone.png" --platform iOS --rendition Default \
  --width 1024 --height 1024 --scale 1 >/dev/null
# ictool cuts iOS's corners; the pickers cut their own, so the corners go white (the icon's own background) and the
# alpha channel goes, as App Store Connect wants for every icon picture.
swift - "$TMP/phone.png" "$PREVIEW" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let image = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(gray: 1, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
context.draw(image, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: args[2]))
SWIFT
echo "$PREVIEW"
