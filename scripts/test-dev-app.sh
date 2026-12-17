#!/bin/bash
# scripts/dev.sh puts CraDev.app together on made-up binaries, engine and Sparkle (CRA_DEV_BIN, --bundle), in a copy of
# the repo's layout: on Chrome's framework (the default since the engine switch) it takes the framework's own helpers
# and builds no CraDev Helper apps (it copied a CraHelper the engine build doesn't make, and failed), and on CEF it
# still does. A second run keeps the bundle; another engine rebuilds it.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
fail() { echo "dev app: $*" >&2; exit 1; }
if ps -axo comm= | awk -F/ '$NF == "CraDev" { found = 1 } END { exit !found }'; then
  echo "Dev app: skipped (a CraDev is running, and dev.sh won't build while one is)"; exit 0
fi
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
PB=/usr/libexec/PlistBuddy

mkdir -p "$T/scripts" "$T/resources" "$T/bin"
cp scripts/dev.sh scripts/helper-entitlements.sh "$T/scripts/"
for f in Info.plist Helper-Info.plist DockTile-Info.plist Cra.entitlements CraHelperJIT.entitlements CraHelperPlugin.entitlements; do
  cp "resources/$f" "$T/resources/$f"
done
echo 'int main(void) { return 0; }' > "$T/main.c"
echo 'int cra_test(void) { return 0; }' > "$T/lib.c"
exe() { mkdir -p "$(dirname "$1")"; cc "$T/main.c" -o "$1"; }
# Signing rewrites a binary, so the built ones are told apart by a string they carry.
marked() { mkdir -p "$(dirname "$1")"; echo "const char *mark = \"$2\"; int main(void) { return mark[0] == 0; }" > "$T/m.c"; cc "$T/m.c" -o "$1"; }
carries() { grep -q "$2" "$1"; }
dylib() { mkdir -p "$(dirname "$1")"; cc -dynamiclib "$T/lib.c" -o "$1"; }
plist() {  # plist <file> <executable> <id> <package type>
  mkdir -p "$(dirname "$1")"
  $PB -c "Add :CFBundleExecutable string $2" -c "Add :CFBundleIdentifier string $3" \
      -c "Add :CFBundlePackageType string $4" "$1" >/dev/null
}
# A versioned framework, as Chrome's and Sparkle's are: Versions/<v> and symlinks to it.
versioned() {  # versioned <framework dir> <version> <name>
  local fw="$1" v="$2" name="$3"
  dylib "$fw/Versions/$v/$name"
  plist "$fw/Versions/$v/Resources/Info.plist" "$name" "test.$v" FMWK
  ln -s "$v" "$fw/Versions/Current"
  ln -s "Versions/Current/$name" "$fw/$name"
  ln -s Versions/Current/Resources "$fw/Resources"
}

marked "$T/bin/Cra" built-cra-main; exe "$T/bin/CraPluginHost"; marked "$T/bin/CraHelper" built-cra-helper; dylib "$T/bin/libCraDockTile.dylib"

SP="$T/vendor/sparkle/Sparkle.framework"
versioned "$SP" B Sparkle
exe "$SP/Versions/B/Autoupdate"
exe "$SP/Versions/B/Updater.app/Contents/MacOS/Updater"
plist "$SP/Versions/B/Updater.app/Contents/Info.plist" Updater test.updater APPL
echo 2.9.0 > "$T/vendor/sparkle/VERSION"

# Chrome's framework with Cra's layer: its helpers (one with Chromium's catalog icon) and tools inside it.
ENG="$T/vendor/engine"
FW="$ENG/Cra Framework.framework"
versioned "$FW" 159.0.1 "Cra Framework"
dylib "$FW/Versions/159.0.1/Libraries/libEGL.dylib"
ln -s Versions/Current/Libraries "$FW/Libraries"
H="$FW/Versions/159.0.1/Helpers/Cra Helper (Renderer).app"
exe "$H/Contents/MacOS/Cra Helper (Renderer)"
plist "$H/Contents/Info.plist" "Cra Helper (Renderer)" test.helper APPL
$PB -c "Add :CFBundleIconName string app" "$H/Contents/Info.plist"
mkdir -p "$H/Contents/Resources" && echo catalog > "$H/Contents/Resources/Assets.car"
exe "$FW/Versions/159.0.1/Helpers/chrome_crashpad_handler"
echo "https://example.invalid/engine-1" > "$ENG/.cra-source"

APP="$T/build/CraDev.app"
# Two minutes at most: a dev.sh that can't build waits for a save instead of failing.
limited() { perl -e 'alarm 120; exec @ARGV' "$@"; }
dev() { env -u CRA_ENGINE CRA_DEV_BIN="$T/bin" CRA_ENGINE_FRAMEWORKS="$ENG" perl -e 'alarm 120; exec @ARGV' "$T/scripts/dev.sh" --bundle 2>&1; }

out="$(dev)" || fail "the engine build failed: $out"
[ "$($PB -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")" = CraDev ] || fail "the executable isn't CraDev"
[ "$($PB -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" = dk.kildahl.cra.dev ] || fail "the bundle id isn't CraDev's"
$PB -c 'Print :CFBundleURLTypes' "$APP/Contents/Info.plist" >/dev/null 2>&1 && fail "CraDev claims cra:// or http links"
$PB -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" >/dev/null 2>&1 && fail "CraDev has an update feed"
carries "$APP/Contents/MacOS/CraDev" built-cra-main || fail "MacOS/CraDev isn't the built Cra"
[ -f "$APP/Contents/MacOS/CraPluginHost" ] || fail "no CraPluginHost"
[ -f "$APP/Contents/PlugIns/CraDockTile.docktileplugin/Contents/MacOS/CraDockTile" ] || fail "no Dock tile plug-in"
[ -f "$APP/Contents/Frameworks/Cra Framework.framework/Cra Framework" ] || fail "no engine framework"
ls "$APP/Contents/Frameworks" | grep -q 'Helper' && fail "the engine build made helper apps of its own: $(ls "$APP/Contents/Frameworks")"
AH="$APP/Contents/Frameworks/Cra Framework.framework/Versions/Current/Helpers/Cra Helper (Renderer).app"
[ -e "$AH/Contents/Resources/Assets.car" ] && fail "the engine's helper keeps Chromium's catalog icon"
$PB -c 'Print :CFBundleIconName' "$AH/Contents/Info.plist" >/dev/null 2>&1 && fail "the engine's helper still names a catalog icon"
codesign --verify --deep --strict "$APP" 2>&1 || fail "the bundle's signature doesn't verify"
cmp -s "$ENG/.cra-source" "$APP/Contents/Resources/engine-source" || fail "the bundle doesn't record its engine"

# Again with nothing changed: the bundle stays; with another engine it is made again.
out="$(dev)" || fail "the second build failed: $out"
grep -q '^Creating ' <<<"$out" && fail "an unchanged engine was copied again"
# A Dock tile Info.plist edit reaches the bundle though the plug-in's binary didn't change, and it stays signed.
DOCK="$APP/Contents/PlugIns/CraDockTile.docktileplugin"
$PB -c "Add :CraTestEdit string dock-edit" "$T/resources/DockTile-Info.plist"
out="$(dev)" || fail "the build after a Dock tile plist edit failed: $out"
[ "$($PB -c 'Print :CraTestEdit' "$DOCK/Contents/Info.plist" 2>/dev/null)" = dock-edit ] ||
  fail "an edit to DockTile-Info.plist didn't reach the bundle"
codesign --verify --strict "$DOCK" 2>&1 || fail "the Dock tile plug-in's signature doesn't verify after its plist changed"
echo "https://example.invalid/engine-2" > "$ENG/.cra-source"
out="$(dev)" || fail "the build on a new engine failed: $out"
grep -q '^Creating ' <<<"$out" || fail "a new engine wasn't copied"

# CEF, while CRA_ENGINE=cef builds remain: its framework, and CraHelper as CraDev's five helpers.
CEF="$T/vendor/cef/Release/Chromium Embedded Framework.framework"
dylib "$CEF/Chromium Embedded Framework"
plist "$CEF/Resources/Info.plist" "Chromium Embedded Framework" test.cef FMWK
dylib "$CEF/Libraries/libEGL.dylib"
echo "https://example.invalid/cef-1" > "$T/vendor/cef/.cra-source"
out="$(CRA_ENGINE=cef CRA_DEV_BIN="$T/bin" limited "$T/scripts/dev.sh" --bundle 2>&1)" || fail "the CEF build failed: $out"
[ -f "$APP/Contents/Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework" ] || fail "no CEF framework"
[ -e "$APP/Contents/Frameworks/Cra Framework.framework" ] && fail "the CEF bundle kept the engine's framework"
for s in "" " (Alerts)" " (GPU)" " (Plugin)" " (Renderer)"; do
  carries "$APP/Contents/Frameworks/CraDev Helper$s.app/Contents/MacOS/CraDev Helper$s" built-cra-helper ||
    fail "no CraDev Helper$s on CEF"
done
echo "Dev app: CraDev on the engine with its own helpers (none of Cra's), kept when unchanged, its Dock tile plist refreshed, remade for a new engine; CEF still gets its five"
