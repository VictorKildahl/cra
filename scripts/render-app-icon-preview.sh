#!/bin/bash
# Renders the pictures of Cra's two Icon Composer icons, both Gilad's, with the white border round the C (PR #935):
#   resources/AppIcon.icon           Segments, the icon macOS 26 shows in the Dock. Settings ▸ Icon's Segments tile on
#                                    macOS 26 (resources/app-icons/segments-glass.png: 512 px, the tile 412 px and centred
#                                    on Apple's grid like the picker's other tiles, GitHub #865), and the iPhone's picture
#                                    of the same icon in App Icon and onboarding (AppIcon-Preview: 1024 px, opaque). The
#                                    iPhone app's own icon is this file too: iOS/Cra/Resources/AppIcon.icon is a copy this
#                                    script refreshes (GitHub #952; actool can't export an icon through a symlink).
#   resources/AppIcon-Original.icon  Original, a picked icon the app hands the Dock as a picture: its tile
#                                    (resources/app-icons/original.png, 512 px on the grid) and the iPhone's alternate
#                                    icon AppIcon-Original with its 512 px preview, square and opaque.
# Run it after changing either icon. Needs Xcode 26 or later (Icon Composer's ictool).
#   scripts/render-app-icon-preview.sh
set -euo pipefail
cd "$(dirname "$0")/.."
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ICTOOL" ] || { echo "render-app-icon-preview.sh: no ictool at $ICTOOL (Xcode 26's Icon Composer)" >&2; exit 1; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CATALOG=iOS/Cra/Resources/Assets.xcassets

# mac_tile <icon> <png>: Icon Composer's Default macOS rendering, 512 px with the tile 412 px and centred.
mac_tile() {
  "$ICTOOL" "$PWD/$1" --export-image --output-file "$TMP/full.png" --platform macOS --rendition Default \
    --width 1024 --height 1024 --scale 1 >/dev/null
  sips -z 412 412 "$TMP/full.png" --out "$TMP/tile.png" >/dev/null
  sips -p 512 512 "$TMP/tile.png" --out "$2" >/dev/null
  echo "$2"
}

# phone <icon> <png> <size>: the iOS rendering at <size> px. ictool cuts iOS's corners; the pickers and the Home
# Screen cut their own, so the corners get the icon's own background (its top-to-bottom gradient, sand or grey) and
# the alpha channel goes, as App Store Connect wants for every icon picture.
phone() {
  "$ICTOOL" "$PWD/$1" --export-image --output-file "$TMP/phone.png" --platform iOS --rendition Default \
    --width 1024 --height 1024 --scale 1 >/dev/null
  swift - "$TMP/phone.png" "$2" "$3" "$PWD/$1/icon.json" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let size = Int(args[3])!
let image = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.interpolationQuality = .high
// The icon's background, "srgb:r,g,b,a" or "gray:w,a" stops from the top of the tile to its bottom.
let icon = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[4]))) as! [String: Any]
let stops = ((icon["fill"] as? [String: Any])?["linear-gradient"] as? [String] ?? ["gray:1,1"]).map { stop -> CGColor in
    let parts = stop.split(separator: ":"), v = parts[1].split(separator: ",").map { CGFloat(Double($0)!) }
    return parts[0] == "gray" ? CGColor(srgbRed: v[0], green: v[0], blue: v[0], alpha: 1) : CGColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: 1)
}
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: (stops.count > 1 ? stops : stops + stops) as CFArray, locations: nil)!
context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])
context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: args[2]))
SWIFT
  echo "$2"
}

mac_tile resources/AppIcon.icon resources/app-icons/segments-glass.png
rm -rf iOS/Cra/Resources/AppIcon.icon
cp -R resources/AppIcon.icon iOS/Cra/Resources/AppIcon.icon
echo "iOS/Cra/Resources/AppIcon.icon"
phone resources/AppIcon.icon "$CATALOG/AppIcon-Preview.imageset/icon.png" 1024

mac_tile resources/AppIcon-Original.icon resources/app-icons/original.png
phone resources/AppIcon-Original.icon "$CATALOG/AppIcon-Original.appiconset/AppIcon.png" 1024
phone resources/AppIcon-Original.icon "$CATALOG/AppIcon-Original-Preview.imageset/icon.png" 512
