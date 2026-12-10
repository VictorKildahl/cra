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

# phone <icon> <png> <size>: the tile alone, square, at <size> px, opaque as App Store Connect wants every icon picture.
# macOS rounds the tile and lights its rim; the iPhone's pickers and Home Screen clip with corners of their own, so a rim
# or corner left in the picture showed as a second edge just inside theirs, a doubled corner (GitHub #1474). So the
# picture starts inside the rim (23 of the tile's 824 px in from each side), and in its corners, where macOS's rounding
# still shows, the tile's own colours carry on outwards from a rounder corner well inside it (radius 42 % of the side).
phone() {
  scripts/render-icon-as-macos.sh "$1" "$TMP/mac.png" 1024
  swift - "$TMP/mac.png" "$2" "$3" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
let size = Int(args[3])!
// The tile on Apple's grid is 824 of 1024 px from 100 px in; its lit rim is the outer 23 px of that.
let image = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let scale = CGFloat(image.width) / 1024
let inset: CGFloat = 100 + 23
let tile = image.cropping(to: CGRect(x: inset * scale, y: inset * scale, width: (1024 - 2 * inset) * scale,
                                     height: (1024 - 2 * inset) * scale))!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.interpolationQuality = .high
context.draw(tile, in: CGRect(x: 0, y: 0, width: size, height: size))
// Each pixel of a corner outside the rounder corner takes the colour where the line from that corner's centre to it
// crosses the rounder corner, a pixel inside it.
let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
let radius = Double(size) * 0.42, reach = radius - 2
for y in 0..<size {
    for x in 0..<size {
        let cx = x < size / 2 ? radius : Double(size) - radius, cy = y < size / 2 ? radius : Double(size) - radius
        let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
        guard (dx < 0) == (x < size / 2), (dy < 0) == (y < size / 2) else { continue }
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > reach else { continue }
        let sx = min(size - 1, max(0, Int(cx + dx / distance * reach))), sy = min(size - 1, max(0, Int(cy + dy / distance * reach)))
        for c in 0..<4 { pixels[(y * size + x) * 4 + c] = pixels[(sy * size + sx) * 4 + c] }
    }
}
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
