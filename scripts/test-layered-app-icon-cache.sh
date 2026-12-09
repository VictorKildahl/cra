#!/bin/bash
# scripts/layered-app-icons.sh keeps the composed icons (GitHub #1399) in build/layered-app-icons for scripts/build.sh
# and scripts/dev.sh, which can run at once; and scripts/compile-layered-app-icons.sh, which fills it, says which icon
# failed and why, and tries a step that failed beside the others once more alone. Both are checked here on a copy of the
# repo's icons and scripts, with stand-ins for the tools: scripts/test-layered-app-icons.sh compiles the real icons.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d "${TMPDIR:-/tmp}/cra-layered-cache.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fail() { echo "layered app icon cache: $*" >&2; exit 1; }
IDS="$(python3 scripts/make-layered-app-icons.py --list)"

repo() {
  local r="$1"
  mkdir -p "$r/scripts" "$r/resources/app-icons"
  cp scripts/layered-app-icons.sh scripts/compile-layered-app-icons.sh scripts/make-layered-app-icons.py \
    scripts/render-icon-as-macos.sh scripts/icon-without-macos27-features.py "$r/scripts/"
  cp -R resources/AppIcon.icon resources/AppIcon-Original.icon "$r/resources/"
  # Only their names count: which picks have a committed picture.
  for f in resources/app-icons/*.png; do : > "$r/resources/app-icons/$(basename "$f")"; done
}

# Whether <dir> holds every pick's bundle and picture, as scripts/build.sh copies them.
complete() {
  local id
  for id in $IDS; do
    [ "$(cat "$1/$id.prefPane/Contents/Resources/Assets.car" 2>/dev/null)" = "$id" ] || return 1
    if [ -e "resources/app-icons/$id.png" ]; then [ -s "$1/$id-glass.png" ] || return 1; else [ -s "$1/$id.png" ] || return 1; fi
  done
}

waitfor() {
  local i=0
  until [ -e "$1" ]; do
    sleep 0.05
    i=$((i + 1))
    [ "$i" -lt 1200 ] || fail "waited a minute for $1"
  done
}

# 1. Two callers at once, both finding no icons: one is halfway through compiling them when the other starts and when it
# finishes, the case where one deleted the folder the other was writing or copying. The stand-in compile writes each
# pick's bundle and picture as the real one does (the bundle deleted, then written), and stops where HOLD_AT says until
# it is let go.
R="$T/repo"
repo "$R"
cat > "$R/scripts/compile-layered-app-icons.sh" <<'SH'
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[ -z "${REFUSE:-}" ] || { echo "stand-in: asked to compile" >&2; exit 1; }
OUT="$1"
mkdir -p "$OUT"
n=0
for id in $(python3 scripts/make-layered-app-icons.py --list); do
  if [ "$n" = "${HOLD_AT:-}" ]; then
    touch "$HOLD.held"
    i=0
    until [ -e "$HOLD.go" ]; do sleep 0.05; i=$((i + 1)); [ "$i" -lt 1200 ] || exit 1; done
  fi
  rm -rf "$OUT/$id.prefPane"
  mkdir -p "$OUT/$id.prefPane/Contents/Resources"
  echo "$id" > "$OUT/$id.prefPane/Contents/Resources/Assets.car"
  if [ -e "resources/app-icons/$id.png" ]; then echo "$id" > "$OUT/$id-glass.png"; else echo "$id" > "$OUT/$id.png"; fi
  n=$((n + 1))
done
SH
chmod +x "$R/scripts/compile-layered-app-icons.sh"
# What scripts/build.sh does with the path it is given.
caller() {
  local out
  out="$("$R/scripts/layered-app-icons.sh")" || return 1
  mkdir -p "$1"
  cp -R "$R/$out/"*.prefPane "$R/$out/"*.png "$1/"
}
HOLD="$T/a" HOLD_AT=10 caller "$T/copy-a" > /dev/null 2> "$T/a.log" &
A=$!
waitfor "$T/a.held"
HOLD="$T/b" HOLD_AT=0 caller "$T/copy-b" > /dev/null 2> "$T/b.log" &
B=$!
waitfor "$T/b.held"
touch "$T/a.go"
wait "$A" || fail "the first caller failed while the second was compiling: $(cat "$T/a.log")"
complete "$T/copy-a" || fail "the first caller copied an incomplete set while the second was compiling"
touch "$T/b.go"
wait "$B" || fail "the second caller failed: $(cat "$T/b.log")"
complete "$T/copy-b" || fail "the second caller copied an incomplete set"
kept="$(ls -A "$R/build/layered-app-icons")"
[ "$(printf '%s\n' "$kept" | wc -l | tr -d ' ')" = 1 ] || fail "build/layered-app-icons holds more than the one stamp: $kept"
complete "$R/build/layered-app-icons/$kept" || fail "the kept icons are incomplete"
# The same inputs give back the kept folder without compiling.
REFUSE=1 "$R/scripts/layered-app-icons.sh" > "$T/c.out" 2>&1 || fail "the same inputs compiled again: $(cat "$T/c.out")"
[ "$(cat "$T/c.out")" = "build/layered-app-icons/$kept" ] || fail "the same inputs gave $(cat "$T/c.out"), not the kept folder"
# --stamp names that folder without compiling or making one, for CI's cache key; a changed icon changes it.
[ "$(REFUSE=1 "$R/scripts/layered-app-icons.sh" --stamp)" = "$kept" ] || fail "--stamp doesn't name the kept folder $kept"
R3="$T/repo3"
repo "$R3"
before="$("$R3/scripts/layered-app-icons.sh" --stamp)"
[ ! -e "$R3/build/layered-app-icons" ] || fail "--stamp made build/layered-app-icons"
echo changed >> "$R3/resources/AppIcon.icon/icon.json"
[ "$("$R3/scripts/layered-app-icons.sh" --stamp)" != "$before" ] || fail "--stamp stays the same for a changed icon"

# 2. A failing tool. The stand-in actool fails for FAIL_ID (once, or every time) with a message of its own, and writes a
# catalog for every other icon; the stand-in drawing is a resized picture.
R="$T/repo2"
repo "$R"
mkdir -p "$T/tools"
cat > "$T/tools/xcrun" <<'SH'
#!/bin/bash
[ "$1 $2 $3" = "--sdk macosx actool" ] || exec /usr/bin/xcrun "$@"
shift 3
while [ $# -gt 0 ]; do
  case "$1" in --compile) out="$2"; shift ;; --app-icon) name="$2"; shift ;; --output-partial-info-plist) plist="$2"; shift ;; esac
  shift
done
if [ "$name" = "AppIcon-$FAIL_ID" ] && { [ "$FAIL_MODE" = always ] || mkdir "$FAIL_MARK" 2> /dev/null; }; then
  echo "stand-in: asset import didn't finish" >&2
  exit 1
fi
echo "$name" > "$out/Assets.car"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconName string $name" "$plist" > /dev/null
SH
cp resources/app-icons/candy.png "$T/picture.png"
printf '#!/bin/bash\nsips -s format png -z "$3" "$3" "%s" --out "$2" > /dev/null\n' "$T/picture.png" > "$R/scripts/render-icon-as-macos.sh"
chmod +x "$T/tools/xcrun" "$R/scripts/render-icon-as-macos.sh"
compiled() {
  local id
  for id in $IDS; do [ -s "$1/$id.prefPane/Contents/Resources/Assets.car" ] || return 1; done
}

PATH="$T/tools:$PATH" FAIL_ID=mono-sand FAIL_MODE=once FAIL_MARK="$T/failed-once" \
  "$R/scripts/compile-layered-app-icons.sh" "$T/once" > /dev/null 2> "$T/once.log" ||
  fail "an actool run that failed once beside the others failed the build: $(cat "$T/once.log")"
compiled "$T/once" || fail "an icon whose actool run failed once beside the others has no bundle"
grep -q "compile mono-sand failed beside the others, trying it alone: .*stand-in: asset import didn't finish" "$T/once.log" ||
  fail "a failed first try doesn't say which icon or what the tool said: $(cat "$T/once.log")"

PATH="$T/tools:$PATH" FAIL_ID=mono-sand FAIL_MODE=always FAIL_MARK="$T/unused" \
  "$R/scripts/compile-layered-app-icons.sh" "$T/always" > /dev/null 2> "$T/always.log" &&
  fail "an icon actool can't compile didn't fail the build"
grep -q "actool couldn't compile mono-sand: .*stand-in: asset import didn't finish" "$T/always.log" ||
  fail "a failed compile doesn't say which icon or what actool said: $(cat "$T/always.log")"

echo "layered app icon cache: two callers at once both copy every icon, --stamp names their folder, a failure names its icon, a failed first try is tried again alone"
