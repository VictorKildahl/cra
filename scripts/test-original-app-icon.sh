#!/bin/bash
# GitHub #1399: Original ships as a layered Icon Composer icon, in a bundle of its own that macOS draws in the icon
# style. This compiles the real icon (one actool run, a few seconds; CraCore's tests don't run actool) and checks what
# the app relies on: the bundle holds a catalog with a light, dark and tinted look that its Info.plist names, macOS
# returns an icon for it that isn't the generic one it gives a bundle it can't read, the same inputs are given back from
# build/original-app-icon-cache without running actool, two builds at once both get a whole bundle, and a build leaves
# alone the cache folder another build (debug beside release) may be copying from.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "original app icon: $*" >&2; exit 1; }

R="$T/repo"
mkdir -p "$R/scripts" "$R/resources"
cp scripts/compile-original-app-icon.sh "$R/scripts/"
cp -R resources/AppIcon-Original.icon "$R/resources/"

# Another stamp's folder, as a release build keeps beside a debug build's: one just used, and one last used in 2020.
for other in in-use long-unused; do
  mkdir -p "$R/build/original-app-icon-cache/$other/original.prefPane/Contents/Resources"
  echo car > "$R/build/original-app-icon-cache/$other/original.prefPane/Contents/Resources/Assets.car"
done
touch -t 202001010000 "$R/build/original-app-icon-cache/long-unused"

# Two builds at once, as scripts/dev.sh and scripts/build.sh can be.
"$R/scripts/compile-original-app-icon.sh" "$T/a" > "$T/a.log" 2>&1 & first=$!
"$R/scripts/compile-original-app-icon.sh" "$T/b" > "$T/b.log" 2>&1 & second=$!
wait "$first" || fail "the first compile failed: $(cat "$T/a.log")"
wait "$second" || fail "the second compile failed: $(cat "$T/b.log")"
[ -s "$R/build/original-app-icon-cache/in-use/original.prefPane/Contents/Resources/Assets.car" ] ||
  fail "a build removed the cache folder another build was using"
[ ! -e "$R/build/original-app-icon-cache/long-unused" ] || fail "a cache folder unused since 2020 was kept"
for out in a b; do
  bundle="$T/$out/original.prefPane"
  [ -s "$bundle/Contents/Resources/Assets.car" ] || fail "$out: no catalog in the bundle"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$bundle/Contents/Info.plist")" = AppIcon-Original ] ||
    fail "$out: the Info.plist doesn't name the icon"
  [ "$(find "$bundle" -type f | wc -l | tr -d ' ')" = 2 ] || fail "$out: the bundle holds more than the catalog and the Info.plist"
done
cmp -s "$T/a/original.prefPane/Contents/Resources/Assets.car" "$T/b/original.prefPane/Contents/Resources/Assets.car" ||
  fail "two builds made different catalogs"

looks="$(xcrun --sdk macosx assetutil --info "$T/a/original.prefPane/Contents/Resources/Assets.car" |
  python3 -c "
import json, sys
print(' '.join(sorted({e.get('Appearance', '') for e in json.load(sys.stdin) if e.get('AssetType') == 'IconImageStack' and e.get('Name') == 'AppIcon-Original'})))")"
for look in NSAppearanceNameAqua NSAppearanceNameDarkAqua ISAppearanceTintable; do
  case " $looks " in *" $look "*) ;; *) fail "the catalog has no $look look ($looks)" ;; esac
done

# macOS draws the icon from the catalog: what it gives for the bundle differs from what it gives a .bundle of the same
# files (a generic icon) and isn't empty.
cp -R "$T/a/original.prefPane" "$T/generic.bundle"
cat > "$T/icon.swift" <<'SWIFT'
import AppKit
func pixels(_ path: String) -> [UInt8] {
    let px = 64
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSWorkspace.shared.icon(forFile: path).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return Array(UnsafeBufferPointer(start: rep.bitmapData!, count: rep.bytesPerRow * px))
}
let layered = pixels(CommandLine.arguments[1]), generic = pixels(CommandLine.arguments[2])
let opaque = stride(from: 3, to: layered.count, by: 4).filter { layered[$0] > 0 }.count
print(layered != generic && opaque > 200 ? "drawn" : "not drawn (\(opaque) opaque pixels, same as generic: \(layered == generic))")
SWIFT
extra_flags=${CRA_TEST_SWIFTC_FLAGS:-}
read -r -a swift_flags <<< "-swift-version 5 ${extra_flags//$'\n'/ }"
drawn="$(xcrun swiftc "${swift_flags[@]}" -o "$T/original-app-icon-tests" "$T/icon.swift" 2>&1 &&
  "$T/original-app-icon-tests" "$T/a/original.prefPane" "$T/generic.bundle")" || fail "icon check: $drawn"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$T/original-app-icon-tests" "$CRA_TEST_KEEP/"
[ "$drawn" = drawn ] || fail "macOS gave no icon of its own for the bundle: $drawn"

# The same inputs give back the kept bundle and run no tool; a changed icon compiles again.
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$*" >> "%s/xcrun.log"\nexit 1\n' "$T" > "$T/bin/xcrun"
chmod +x "$T/bin/xcrun"
PATH="$T/bin:$PATH" "$R/scripts/compile-original-app-icon.sh" "$T/c" > /dev/null 2>&1 || fail "the same inputs compiled again"
[ ! -s "$T/xcrun.log" ] && cmp -s "$T/a/original.prefPane/Contents/Resources/Assets.car" "$T/c/original.prefPane/Contents/Resources/Assets.car" ||
  fail "the same inputs compiled again ($(cat "$T/xcrun.log" 2>/dev/null))"
printf '\n' >> "$R/resources/AppIcon-Original.icon/icon.json"
! PATH="$T/bin:$PATH" "$R/scripts/compile-original-app-icon.sh" "$T/d" > "$T/d.log" 2>&1 && grep -q actool "$T/xcrun.log" ||
  fail "a changed icon gave back the older bundle"
# A failing actool says which tool failed and what it printed.
grep -q "actool failed" "$T/d.log" || fail "a failed actool wasn't named in the output: $(cat "$T/d.log")"
echo "original app icon: bundle compiled once, macOS draws it, the cache gives it back, a changed icon compiles again"
