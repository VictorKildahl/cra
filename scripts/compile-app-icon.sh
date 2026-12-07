#!/bin/bash
# Builds Cra's icon from resources/AppIcon.icon (Gilad's Icon Composer icon, PR #690) into <out>:
#   Assets.car + partial.plist  the catalog macOS 26 and later draw in the Dark, Clear and Tinted icon styles
#                               (CFBundleIconName AppIcon; a plain .icns stays as drawn, GitHub #739)
#   AppIcon.icns                the icon on macOS 14 and 15, the Alerts helper's and the DMG's: the icon as macOS 26
#                               draws it in the Dock (scripts/render-icon-as-macos.sh), 1024 px on Apple's grid
#                               (actool's own .icns stops at 256 px)
#   segments-glass.png          Settings ▸ Icon's Segments tile on macOS 26, the same picture at 512 px (GitHub #865)
#   scripts/compile-app-icon.sh <out dir>
# The icon uses macOS 27 features (refraction, the specular highlight inside each segment) that only Xcode 27's
# actool and ictool read; Xcode 26's can't open the file. On an older Xcode this builds from a copy without them and
# says so, for day-to-day builds. A release (CRA_RELEASE=1) refuses: it ships the icon as designed, as
# .github/workflows/release.yml does on Xcode 27.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: scripts/compile-app-icon.sh <out dir>}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
ICON="$PWD/resources/AppIcon.icon"
# The same inputs make the same files, so they are kept in build/app-icon-cache/<stamp>: the Xcode, the macOS that draws
# the pictures, CRA_RELEASE, the icon's files and these two scripts (scripts/build.sh's stamp). The build and CraCore's
# icon tests then compile it once a change, not each time.
STAMP="$({ cat "$(xcode-select -p)/../version.plist" 2>/dev/null; sw_vers -productVersion; printf '%s\n' "${CRA_RELEASE:-}"; \
  find resources/AppIcon.icon -type f | sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done; \
  cat scripts/compile-app-icon.sh scripts/render-icon-as-macos.sh; } | shasum | cut -c1-16)"
CACHE="$PWD/build/app-icon-cache/$STAMP"
FILES=(Assets.car partial.plist AppIcon.icns segments-glass.png)
cached() { local f; for f in "${FILES[@]}"; do [ -s "$CACHE/$f" ] || return 1; done; }
if cached; then
  for f in "${FILES[@]}"; do cp "$CACHE/$f" "$OUT/$f"; done
  exit 0
fi
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[ -x "$ICTOOL" ] || { echo "compile-app-icon.sh: no ictool at $ICTOOL (Xcode's Icon Composer)" >&2; exit 1; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cra-app-icon.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

XCODE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$(xcode-select -p)/../version.plist" 2>/dev/null || true)"
if [ "${XCODE%%.*}" -lt 27 ] 2>/dev/null; then
  if [ "${CRA_RELEASE:-}" = 1 ]; then
    echo "compile-app-icon.sh: a release needs Xcode 27 (this is Xcode $XCODE): it renders the icon's macOS 27 features" >&2
    exit 1
  fi
  echo "compile-app-icon.sh: Xcode $XCODE can't read the icon's macOS 27 features; this build's icon goes without them" >&2
  cp -R "$ICON" "$TMP/AppIcon.icon"
  python3 - "$TMP/AppIcon.icon/icon.json" <<'EOF'
import json, sys
path = sys.argv[1]
icon = json.load(open(path))
icon.pop("features", None)
for group in icon.get("groups", []):
    if isinstance(group.get("specular"), str):
        group["specular"] = True
json.dump(icon, open(path, "w"), indent=2)
EOF
  ICON="$TMP/AppIcon.icon"
fi

# The macOS drawing of the icon (below) runs while actool compiles the catalog.
scripts/render-icon-as-macos.sh "$ICON" "$TMP/grid.png" 1024 2> "$TMP/render.log" &
RENDER=$!

# Both tools resolve relative paths against their own server's folder, not this one, and report a file they can't
# open on stdout with a zero exit: the outputs are checked instead.
mkdir -p "$TMP/actool"
xcrun --sdk macosx actool "$ICON" --compile "$TMP/actool" --app-icon AppIcon \
  --platform macosx --target-device mac --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$OUT/partial.plist" --output-format human-readable-text --errors --warnings > /dev/null
[ -s "$TMP/actool/Assets.car" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$OUT/partial.plist" 2>/dev/null)" = AppIcon ] ||
  { echo "compile-app-icon.sh: actool made no AppIcon catalog from $ICON" >&2; exit 1; }
cp "$TMP/actool/Assets.car" "$OUT/Assets.car"

# The pictures are the icon as macOS draws it in the Dock, glass shine included, already on Apple's grid (the tile 824
# of 1024 px, centred; 412 of 512 for the picker's tiles). ictool draws it flatter; it's only the fallback for a Mac
# that can't draw app icons here (no login session), with a warning.
if ! wait "$RENDER"; then
  echo "compile-app-icon.sh: macOS couldn't draw the icon ($(tr '\n' ' ' < "$TMP/render.log")); its pictures come from ictool, flatter than the Dock" >&2
  "$ICTOOL" "$ICON" --export-image --output-file "$TMP/full.png" --platform macOS --rendition Default \
    --width 1024 --height 1024 --scale 1 > /dev/null
  [ -s "$TMP/full.png" ] || { echo "compile-app-icon.sh: ictool rendered nothing from $ICON" >&2; exit 1; }
  sips -z 824 824 "$TMP/full.png" --out "$TMP/tile.png" > /dev/null
  sips -p 1024 1024 "$TMP/tile.png" --out "$TMP/grid.png" > /dev/null
fi
mkdir -p "$TMP/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$TMP/grid.png" --out "$TMP/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
  sips -z $((size * 2)) $((size * 2)) "$TMP/grid.png" --out "$TMP/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
done
sips -z 512 512 "$TMP/grid.png" --out "$OUT/segments-glass.png" > /dev/null
# Losslessly recompress sips' PNGs (keeps identical RGBA pixels, colour profile and DPI, drops eXIf and uses max deflate).
if command -v oxipng >/dev/null 2>&1; then
  oxipng -q -o 4 --strip safe "$TMP/AppIcon.iconset"/*.png "$OUT/segments-glass.png"
else
  python3 - "$TMP/AppIcon.iconset"/*.png "$OUT/segments-glass.png" <<'EOF'
import struct, sys, zlib

# pHYs too: it holds the DPI, which sets the size NSImage and Finder give the picture.
KEEP = {b"IHDR", b"PLTE", b"tRNS", b"iCCP", b"sRGB", b"gAMA", b"cHRM", b"pHYs", b"IEND"}
def recompress(path):
    raw = open(path, "rb").read()
    if raw[:8] != b"\x89PNG\r\n\x1a\n":
        return
    pos, idat, chunks = 8, bytearray(), []
    while pos < len(raw):
        length, ctype = struct.unpack(">I4s", raw[pos:pos+8])
        data = raw[pos+8:pos+8+length]
        pos += 12 + length
        if ctype == b"IDAT":
            idat.extend(data)
        elif ctype in KEEP:
            chunks.append((ctype, data))
    decoded = zlib.decompress(bytes(idat))
    recompressed = zlib.compress(decoded, 9)
    assert zlib.decompress(recompressed) == decoded, f"pixel stream mismatch for {path}"
    out = bytearray(b"\x89PNG\r\n\x1a\n")
    for ctype, data in chunks:
        if ctype == b"IEND":
            out.extend(struct.pack(">I", len(recompressed)) + b"IDAT" + recompressed + struct.pack(">I", zlib.crc32(b"IDAT" + recompressed) & 0xffffffff))
        out.extend(struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xffffffff))
    if len(out) < len(raw):
        open(path, "wb").write(out)

# One file per thread: zlib lets go of the interpreter while it compresses.
from concurrent.futures import ThreadPoolExecutor
with ThreadPoolExecutor() as pool:
    list(pool.map(recompress, sys.argv[1:]))
EOF
fi
iconutil -c icns "$TMP/AppIcon.iconset" -o "$OUT/AppIcon.icns"

# Kept for the next build or test with the same inputs; renamed into place whole, as another one may store it too.
mkdir -p "$(dirname "$CACHE")"
STORE="$(mktemp -d "$(dirname "$CACHE")/.store.XXXXXX")"
for f in "${FILES[@]}"; do cp "$OUT/$f" "$STORE/$f"; done
if [ -d "$CACHE" ]; then rm -rf "$STORE"; else mv "$STORE" "$CACHE" 2>/dev/null || rm -rf "$STORE"; fi
for old in "$(dirname "$CACHE")"/*; do [ "$old" = "$CACHE" ] || rm -rf "$old"; done
