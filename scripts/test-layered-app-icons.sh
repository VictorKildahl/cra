#!/bin/bash
# The composed icons (GitHub #1399) as scripts/build.sh ships them, compiled from the real icons with Xcode's tools by
# scripts/compile-layered-app-icons.sh: each layered pick (scripts/make-layered-app-icons.py --list, CraCore's
# AppIconBundle.layeredIDs) is a bundle, <id>.prefPane, that macOS reads the icon of from its catalog, named by
# CFBundleIconName, with a light, a dark and a tinted look and no executable to run; a pick without a committed picture
# for macOS 14 and 15 (resources/app-icons/<id>.png) gets one drawn beside it, and one with a committed picture gets
# <id>-glass.png, the drawing Settings ▸ Icon's tiles show on macOS 26. This took 284 s inside CraCore's tests on CI
# (8 Dec 2026), which keep only the fast checks of the generator's icons.
# The bundles are the ones scripts/layered-app-icons.sh keeps for build.sh, compiled again only when an icon or a
# script that makes them changed: compiling all of them here on every run took 232–363 s of CI's Tests job, and the
# build jobs compiled them again (9 Dec 2026). CI keeps that folder between runs.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d "${TMPDIR:-/tmp}/cra-layered-icons.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fail() { echo "layered app icons: $*" >&2; exit 1; }

OUT="$(scripts/layered-app-icons.sh 2> "$T/compile.log")" ||
  fail "compile-layered-app-icons.sh failed: $(cat "$T/compile.log")"
n=0
for id in $(python3 scripts/make-layered-app-icons.py --list); do
  bundle="$OUT/$id.prefPane"
  name="AppIcon-$id"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$bundle/Contents/Info.plist" 2>/dev/null)" = "$name" ] ||
    fail "$id.prefPane's Info.plist doesn't name $name in CFBundleIconName"
  ! /usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$bundle/Contents/Info.plist" > /dev/null 2>&1 ||
    fail "$id.prefPane names an executable"
  xcrun --sdk macosx assetutil --info "$bundle/Contents/Resources/Assets.car" > "$T/$id.json" 2> /dev/null ||
    fail "assetutil can't read $id.prefPane's catalog"
  python3 -I - "$T/$id.json" "$name" <<'PY' || fail "$id.prefPane's catalog lacks a look"
import json, sys
entries, name = json.load(open(sys.argv[1])), sys.argv[2]
looks = {e.get("Appearance") for e in entries if e.get("AssetType") == "IconImageStack" and e.get("Name") == name}
missing = {"NSAppearanceNameAqua", "NSAppearanceNameDarkAqua", "ISAppearanceTintable"} - looks
if missing:
    sys.exit(f"{name}: no {sorted(missing)} in {sorted(l for l in looks if l)}")
PY
  if [ -e "resources/app-icons/$id.png" ]; then picture="$OUT/$id-glass.png"; else picture="$OUT/$id.png"; fi
  [ "$(sips -g pixelWidth "$picture" 2>/dev/null | awk '/pixelWidth/ { print $2 }')" = 512 ] ||
    fail "$id has no 512 px picture drawn at build time ($(basename "$picture"))"
  n=$((n + 1))
done
[ "$n" -gt 0 ] || fail "make-layered-app-icons.py --list gave no ids"
echo "layered app icons: $n picks compile into bundles with a light, a dark and a tinted look, each with its picture"
