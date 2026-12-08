#!/bin/bash
# Builds <out>/original.prefPane from resources/AppIcon-Original.icon (GitHub #1399): a bundle that holds nothing but the
# icon's catalog (Contents/Resources/Assets.car) and an Info.plist naming it in CFBundleIconName.
#   scripts/compile-original-app-icon.sh <out dir>
# macOS 26 and later draw an Icon Composer icon in the icon style picked in System Settings > Appearance (Default, Dark,
# Clear, Tinted), glass included, only as a bundle's own icon: a picture the app hands the Dock stays as drawn. Cra.app's
# own icon is Segments, so Original gets a bundle of its own, and the app asks macOS for that bundle's icon with
# NSWorkspace.icon(forFile:). The extension is what makes macOS read the icon: it does for .app (only with an executable,
# else it badges the icon), .appex and .prefPane, and gives .bundle and .plugin a generic one. .prefPane needs no
# executable, and nothing loads it from Cra.app's Resources (System Settings reads only the PreferencePanes folders).
# Like scripts/compile-app-icon.sh, on Xcode 26 this builds from a copy without the icon's macOS 27 features, and a release
# (CRA_RELEASE=1) refuses to.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: scripts/compile-original-app-icon.sh <out dir>}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
ICON="$PWD/resources/AppIcon-Original.icon"
NAME=AppIcon-Original
# build/original-app-icon-cache/<stamp>/original.prefPane, stamped like scripts/compile-app-icon.sh's cache. It is built in a
# folder of its own and renamed into place whole, so a build that runs while another one stores it reads all of it or none.
# A debug and a release build have different stamps and can run at once, so another stamp's folder is only removed once
# no build has used it for an hour: a build marks the folder it copies from.
STAMP="$({ cat "$(xcode-select -p)/../version.plist" 2>/dev/null; sw_vers -productVersion; printf '%s\n' "${CRA_RELEASE:-}"; \
  find resources/AppIcon-Original.icon -type f | sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done; \
  cat scripts/compile-original-app-icon.sh; } | shasum | cut -c1-16)"
CACHE="$PWD/build/original-app-icon-cache/$STAMP"
publish() { rm -rf "$OUT/original.prefPane"; cp -R "$CACHE/original.prefPane" "$OUT/original.prefPane"; }
if [ -s "$CACHE/original.prefPane/Contents/Resources/Assets.car" ]; then touch "$CACHE"; publish; exit 0; fi

fail() { echo "compile-original-app-icon.sh: $*" >&2; exit 1; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cra-original-icon.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

XCODE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$(xcode-select -p)/../version.plist" 2>/dev/null || true)"
if [ "${XCODE%%.*}" -lt 27 ] 2>/dev/null; then
  [ "${CRA_RELEASE:-}" != 1 ] || fail "a release needs Xcode 27 (this is Xcode $XCODE): it renders the icon's macOS 27 features"
  echo "compile-original-app-icon.sh: Xcode $XCODE can't read the icon's macOS 27 features; this build's icon goes without them" >&2
  cp -R "$ICON" "$TMP/$NAME.icon"
  python3 - "$TMP/$NAME.icon/icon.json" <<'PY'
import json, sys
path = sys.argv[1]
icon = json.load(open(path))
icon.pop("features", None)
for group in icon.get("groups", []):
    if isinstance(group.get("specular"), str):
        group["specular"] = True
json.dump(icon, open(path, "w"), indent=2)
PY
  ICON="$TMP/$NAME.icon"
fi

# actool resolves relative paths against its own server's folder, and reports a file it can't open on stdout with a zero
# exit: the output is checked instead, and shown when it is missing.
mkdir -p "$TMP/actool"
xcrun --sdk macosx actool "$ICON" --compile "$TMP/actool" --app-icon "$NAME" \
  --platform macosx --target-device mac --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$TMP/partial.plist" --errors --warnings > "$TMP/actool.log" 2>&1 ||
  fail "actool failed on $ICON: $(cat "$TMP/actool.log")"
[ -s "$TMP/actool/Assets.car" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$TMP/partial.plist" 2>/dev/null)" = "$NAME" ] ||
  fail "actool made no $NAME catalog from $ICON: $(cat "$TMP/actool.log")"

STORE="$TMP/store/original.prefPane"
mkdir -p "$STORE/Contents/Resources"
cp "$TMP/actool/Assets.car" "$STORE/Contents/Resources/Assets.car"
# macOS caches a bundle's icon by its identifier and path, so a changed icon gets a new identifier: an updated Cra would
# otherwise show the icon it had before.
DIGEST="$(find "$ICON" -type f | sort | while IFS= read -r f; do cat "$f"; done | shasum | cut -c1-12)"
cat > "$STORE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dk.kildahl.cra.app-icon.original.$DIGEST</string>
  <key>CFBundleIconName</key><string>$NAME</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
</dict>
</plist>
PLIST

mkdir -p "$(dirname "$CACHE")"
STAGE="$(mktemp -d "$(dirname "$CACHE")/.store.XXXXXX")"
mv "$STORE" "$STAGE/original.prefPane"
if [ -d "$CACHE" ]; then rm -rf "$STAGE"; else mv "$STAGE" "$CACHE" 2>/dev/null || rm -rf "$STAGE"; fi
[ -s "$CACHE/original.prefPane/Contents/Resources/Assets.car" ] || fail "could not keep the bundle in $CACHE"
find "$(dirname "$CACHE")" -mindepth 1 -maxdepth 1 ! -name "$STAMP" -mmin +60 -exec rm -rf {} + 2> /dev/null || true
publish
