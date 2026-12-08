#!/bin/bash
# scripts/compile-app-icon.sh keeps what it made in build/app-icon-cache/<stamp> and gives it back for the same inputs (the
# build and CraCore's two icon tests ran it in full each time): a copy of the repo's icon and scripts, here.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "app icon cache: $*" >&2; exit 1; }
R="$T/repo"
mkdir -p "$R/scripts" "$R/resources"
cp scripts/compile-app-icon.sh scripts/render-icon-as-macos.sh scripts/icon-without-macos27-features.py "$R/scripts/"
cp -R resources/AppIcon.icon "$R/resources/"
# What this checks is the cache, not the icon (CraCore's AppIconCatalogTests and AppIconGridTests compile the real one,
# and every build does), so the copy compiles with stand-ins: an actool that writes a catalog made from the icon's files,
# and a drawing that is a resized picture. The real ones took 6 s here and 67 s on CI.
mkdir -p "$T/tools"
cat > "$T/tools/xcrun" <<'SH'
#!/bin/bash
[ "$1 $2 $3" = "--sdk macosx actool" ] || exec /usr/bin/xcrun "$@"
icon="$4"; shift 4
while [ $# -gt 0 ]; do
  case "$1" in --compile) out="$2"; shift ;; --output-partial-info-plist) plist="$2"; shift ;; esac
  shift
done
find "$icon" -type f | sort | while IFS= read -r f; do cat "$f"; done | shasum > "$out/Assets.car"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$plist" > /dev/null
SH
cp resources/app-icons/candy.png "$T/picture.png"
printf '#!/bin/bash
sips -s format png -z "$3" "$3" "%s" --out "$2" > /dev/null
' "$T/picture.png" > "$R/scripts/render-icon-as-macos.sh"
chmod +x "$T/tools/xcrun" "$R/scripts/render-icon-as-macos.sh"
PATH="$T/tools:$PATH" "$R/scripts/compile-app-icon.sh" "$T/a" > /dev/null 2>&1 || fail "the first compile failed"
[ "$(ls "$R/build/app-icon-cache" | wc -l | tr -d ' ')" = 1 ] || fail "nothing kept in build/app-icon-cache"
kept="$R/build/app-icon-cache/$(ls "$R/build/app-icon-cache")"
for f in Assets.car partial.plist AppIcon.icns segments-glass.png; do
  cmp -s "$T/a/$f" "$kept/$f" || fail "$f kept isn't the one made"
done
# Then through an xcrun that only says it was called: the same inputs give back the kept files and run no tool...
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$*" >> "%s/xcrun.log"\nexit 1\n' "$T" > "$T/bin/xcrun"
chmod +x "$T/bin/xcrun"
PATH="$T/bin:$PATH" "$R/scripts/compile-app-icon.sh" "$T/b" > /dev/null 2>&1 || fail "the same inputs compiled again"
[ ! -s "$T/xcrun.log" ] && cmp -s "$T/a/Assets.car" "$T/b/Assets.car" || fail "the same inputs compiled again ($(cat "$T/xcrun.log" 2>/dev/null))"
# ...and a changed file of the icon compiles again.
printf '\n' >> "$R/resources/AppIcon.icon/icon.json"
! PATH="$T/bin:$PATH" "$R/scripts/compile-app-icon.sh" "$T/c" > /dev/null 2>&1 && grep -q actool "$T/xcrun.log" ||
  fail "a changed icon gave back the older files"
echo "app icon cache: the same inputs give back the kept files, a changed icon compiles again"
