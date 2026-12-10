#!/bin/bash
# Renders the pictures of Cra's two Icon Composer icons, both Gilad's, with the white border round the C (PR #935):
#   resources/AppIcon.icon           Segments, the icon macOS 26 shows in the Dock. Settings ▸ Icon's Segments tile on
#                                    macOS 26 (resources/app-icons/segments-glass.png: 512 px, the tile 412 px and centred
#                                    on Apple's grid like the picker's other tiles, GitHub #865), and the iPhone's picture
#                                    of the same icon in App Icon and onboarding (AppIcon-Preview: 1024 px, opaque). The
#                                    iPhone app's own icon is this file too: iOS/Cra/Resources/AppIcon.icon is a copy this
#                                    script refreshes (GitHub #952; actool can't export an icon through a symlink).
#   resources/AppIcon-Original.icon  Original, a picked icon the app hands the Dock as a picture: its tile
#                                    (resources/app-icons/original.png, 512 px on the grid) and the iPhone's 512 px
#                                    preview, square and opaque. The iPhone's alternate icon AppIcon-Original is this
#                                    file too, a copy as Segments' is, so the Home Screen draws it in its Light, Dark,
#                                    Clear and Tinted styles (GitHub #1399). The iPhone's keeps the border round
#                                    the C white in Dark, as Arc Search's icon does (PR #1471); the Mac's greys it.
# The iPhone's Midnight, Mono and Violet are Icon Composer icons as well (#1399): copies of the composed icons
# scripts/make-layered-app-icons.py writes for the Mac, under the names iOS knows them by. Their pictures in the
# picker stay scripts/make-app-icons.swift --ios's.
# Every picture is the icon as macOS draws it in the Dock, glass shine included (scripts/render-icon-as-macos.sh);
# Icon Composer's ictool draws the same file flatter (Victor, 30 Nov 2026). Run it after changing either icon.
#   scripts/render-app-icon-preview.sh
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CATALOG=iOS/Cra/Resources/Assets.xcassets

# mac_tile <icon> <png>: 512 px, the tile 412 px and centred, as macOS draws it on its grid.
mac_tile() {
  scripts/render-icon-as-macos.sh "$1" "$2" 512
  echo "$2"
}

# phone <icon> <png> <size>: the tile alone, square, at <size> px. macOS rounds the tile's corners; the iPhone's pickers
# and Home Screen round their own, so the corners get the icon's own background (its top-to-bottom gradient, sand or
# grey) and the alpha channel goes, as App Store Connect wants for every icon picture.
phone() {
  scripts/render-icon-as-macos.sh "$1" "$TMP/mac.png" 1024
  swift - "$TMP/mac.png" "$2" "$3" "$PWD/$1/icon.json" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let size = Int(args[3])!
// The tile on Apple's grid: 824 of 1024 px from 100 px in.
let image = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let scale = CGFloat(image.width) / 1024
let tile = image.cropping(to: CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale))!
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
context.draw(tile, in: CGRect(x: 0, y: 0, width: size, height: size))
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
rm -rf iOS/Cra/Resources/AppIcon-Original.icon
cp -R resources/AppIcon-Original.icon iOS/Cra/Resources/AppIcon-Original.icon
python3 - iOS/Cra/Resources/AppIcon-Original.icon/icon.json <<'PY'
import json, sys
icon = json.load(open(sys.argv[1]))
for group in icon["groups"]:
    for layer in group["layers"]:
        if layer["name"] == "bubble":
            layer["fill-specializations"] = [f for f in layer["fill-specializations"] if f.get("appearance") != "dark"]
with open(sys.argv[1], "w") as f:
    json.dump(icon, f, indent=2)
    f.write("\n")
PY
echo "iOS/Cra/Resources/AppIcon-Original.icon"

scripts/make-layered-app-icons.py "$TMP/composed" > /dev/null
for pair in midnight:Midnight mono:Mono violet:Violet; do
  rm -rf "iOS/Cra/Resources/AppIcon-${pair#*:}.icon"
  cp -R "$TMP/composed/AppIcon-${pair%%:*}.icon" "iOS/Cra/Resources/AppIcon-${pair#*:}.icon"
  echo "iOS/Cra/Resources/AppIcon-${pair#*:}.icon"
done
phone resources/AppIcon-Original.icon "$CATALOG/AppIcon-Original-Preview.imageset/icon.png" 512
