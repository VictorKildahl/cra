#!/bin/bash
# Dev loop: debug build into build/CraDev.app, launch it, and rebuild + relaunch on
# every save under Sources/, Packages/CraCore/Sources/ or resources/.
#   scripts/dev.sh           watch and relaunch (Ctrl-C quits the app too)
#   scripts/dev.sh --once    build and launch once, logs in this terminal
#   scripts/dev.sh --bundle  build build/CraDev.app and stop, without launching it
#   CRA_DATA_DIR=<dir> scripts/dev.sh    use another profile (default build/dev-data)
#   CRA_ENGINE=cef scripts/dev.sh        on CEF (vendor/cef), as scripts/build.sh builds it
#   CRA_DEV_BIN=<dir>        take Cra, CraPluginHost and libCraDockTile.dylib (and CraHelper on CEF)
#                            from <dir> instead of compiling, and the engine from CRA_ENGINE_FRAMEWORKS
#                            without fetching it (scripts/test-dev-app.sh)
# CraDev is its own app (executable name, bundle id, profile), so it runs next to the
# installed Cra, `killall Cra` elsewhere leaves it alone, and it never claims cra:// or
# http links. The engine is Chrome's framework with Cra's layer (vendor/engine, scripts/fetch-engine.sh), whose helpers
# come with it, as in scripts/build.sh; it is copied and signed when its pinned source changes, and ordinary rebuilds
# swap the Cra binaries, in a separate SwiftPM scratch dir so parallel `scripts/build.sh` runs don't collide.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
NAME=CraDev
APP="$ROOT/build/$NAME.app"
export CRA_DATA_DIR="${CRA_DATA_DIR:-$ROOT/build/dev-data}"
PB=/usr/libexec/PlistBuddy
PID=""
MODE="${1:-}"

ENGINE="${CRA_ENGINE:-chromium}"
if [ "$ENGINE" = cef ]; then
  FW_NAME="Chromium Embedded Framework"
  FW_SRC="$ROOT/vendor/cef/Release/$FW_NAME.framework"
  ENGINE_SOURCE="$ROOT/vendor/cef/.cra-source"
  SCRATCH="$ROOT/.build/dev"
  FETCH=scripts/fetch-cef.sh
else
  # Package.swift reads both: Chrome's framework and no CraHelper (its helpers come inside it).
  export CRA_ENGINE=chromium CRA_ENGINE_FRAMEWORKS="${CRA_ENGINE_FRAMEWORKS:-$ROOT/vendor/engine}"
  FW_NAME="Cra Framework"
  FW_SRC="$CRA_ENGINE_FRAMEWORKS/$FW_NAME.framework"
  ENGINE_SOURCE="$CRA_ENGINE_FRAMEWORKS/.cra-source"
  # Its own SwiftPM folder: Package.swift differs between the engines.
  SCRATCH="$ROOT/.build/dev-engine"
  FETCH=scripts/fetch-engine.sh
fi
STAMP="$SCRATCH/.dev-stamp"
FW="$APP/Contents/Frameworks/$FW_NAME.framework"

# CEF's helpers, which Cra builds (CraHelper): "<name suffix>|<plist suffix>", as in scripts/build.sh.
HELPERS=("|" " (Alerts)|.alerts" " (GPU)|.gpu" " (Plugin)|.plugin" " (Renderer)|.renderer")
[ "$ENGINE" = cef ] || HELPERS=()

# A helper, ad-hoc signed with the entitlements a release gives it (scripts/helper-entitlements.sh, #1793).
sign_helper() {
  local ent
  ent="$(scripts/helper-entitlements.sh "$1")"
  if [ -n "$ent" ]; then codesign --force --sign - --entitlements "$ent" "$1"; else codesign --force --sign - "$1"; fi
}

bootstrap() {
  echo "Creating $APP with the current engine and Sparkle builds..."
  rm -rf "$APP" || return 1
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" || return 1
  sed -e "s/__VERSION__/0.0.0-dev/" -e "s/__BUILD__/0/" resources/Info.plist > "$APP/Contents/Info.plist"
  $PB -c "Set :CFBundleExecutable $NAME" -c "Set :CFBundleIdentifier dk.kildahl.cra.dev" \
      -c "Set :CFBundleName $NAME" -c "Set :CFBundleDisplayName $NAME" \
      -c "Delete :CFBundleURLTypes" -c "Delete :CFBundleDocumentTypes" \
      -c "Delete :UTExportedTypeDeclarations" "$APP/Contents/Info.plist"
  $PB -c "Delete :SUFeedURL" "$APP/Contents/Info.plist"
  echo -n "APPL????" > "$APP/Contents/PkgInfo"
  [ -f resources/AppIcon.icns ] && cp resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp -cRp "$FW_SRC" "$FW" 2>/dev/null || ditto "$FW_SRC" "$FW" || return 1
  if [ "$ENGINE" = cef ]; then
    find "$FW/Libraries" -name '*.dylib' -exec codesign --force --sign - {} \; 2>/dev/null || return 1
  else
    # As scripts/build.sh: Chrome's helpers take Cra's .icns, not Chromium's icon from their asset catalog, and are
    # signed before the framework. Libraries is a symlink into Versions/<version>, hence the slash.
    for helper in "$FW/Versions/"*/Helpers/*.app; do
      rm -f "$helper/Contents/Resources/Assets.car"
      $PB -c "Delete :CFBundleIconName" "$helper/Contents/Info.plist" 2>/dev/null || true
    done
    find "$FW/Libraries/" -name '*.dylib' -exec codesign --force --sign - {} \; 2>/dev/null || return 1
    for h in "$FW"/Versions/Current/Helpers/*; do
      case "$h" in
        *.app) sign_helper "$h" || return 1 ;;
        *) codesign --force --sign - "$h" || return 1 ;;
      esac
    done
  fi
  codesign --force --sign - "$FW" || return 1
  cp -cRp "$ROOT/vendor/sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework" 2>/dev/null || \
    ditto "$ROOT/vendor/sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework" || return 1
  local sparkle="$APP/Contents/Frameworks/Sparkle.framework"
  rm -rf "$sparkle/Versions/B/XPCServices" "$sparkle/XPCServices"
  codesign --force --sign - "$sparkle/Versions/B/Autoupdate" || return 1
  codesign --force --sign - "$sparkle/Versions/B/Updater.app" || return 1
  codesign --force --sign - "$sparkle" || return 1
  for entry in "${HELPERS[@]+"${HELPERS[@]}"}"; do
    local ns="${entry%%|*}" ps="${entry#*|}"
    local helper="$APP/Contents/Frameworks/$NAME Helper$ns.app"
    mkdir -p "$helper/Contents/MacOS"
    sed -e "s/__NAME_SUFFIX__/$ns/g" -e "s/__PLIST_SUFFIX__/$ps/g" -e "s/__VERSION__/0.0.0-dev/" -e "s/__BUILD__/0/" \
        -e "s/Cra Helper/$NAME Helper/g" -e "s/dk\.kildahl\.cra\.helper/dk.kildahl.cra.dev.helper/" \
        resources/Helper-Info.plist > "$helper/Contents/Info.plist"
    echo -n "APPL????" > "$helper/Contents/PkgInfo"
  done
  cp "$ENGINE_SOURCE" "$APP/Contents/Resources/engine-source" || return 1
  cp "$ROOT/vendor/sparkle/VERSION" "$APP/Contents/Resources/sparkle-version" || return 1
}

# A separately launched CraDev (or a second watch process) must be quit before its
# bundle is changed. Match helper names too: they may briefly outlive the main app.
dev_app_running() {
  ps -axo comm= | awk -F/ -v name="$NAME" \
    '$NF == name || index($NF, name " Helper") == 1 { found = 1 } END { exit !found }'
}

# The engine and the bundle need rebuilding: a missing piece, or another engine or Sparkle than the bundle has.
needs_bootstrap() {
  [ -f "$FW/$FW_NAME" ] && [ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || return 0
  if [ "$ENGINE" = cef ]; then [ -d "$APP/Contents/Frameworks/$NAME Helper.app" ] || return 0; fi
  cmp -s "$ENGINE_SOURCE" "$APP/Contents/Resources/engine-source" || return 0
  cmp -s "$ROOT/vendor/sparkle/VERSION" "$APP/Contents/Resources/sparkle-version" || return 0
  return 1
}

# Compile while the current app is usable, then stop it before changing its bundle.
build() {
  mkdir -p "$SCRATCH"
  touch "$STAMP"
  local bin
  if [ -n "${CRA_DEV_BIN:-}" ]; then
    bin="$CRA_DEV_BIN"
  else
    "$FETCH" >/dev/null || return 1
    scripts/fetch-sparkle.sh >/dev/null || return 1
    # Linked like build.sh, so CraDev records this Mac's SDK and gets its windows (#876).
    source scripts/swift-sdk-args.sh
    source scripts/slim-app-module.sh; slim_app_module
    swift build -c debug --disable-index-store --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}" || return 1
    source scripts/swift-bin-path.sh
    bin="$(swift_bin_path -c debug --disable-index-store --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}")" || return 1
  fi
  stop
  for _ in $(seq 20); do dev_app_running || break; sleep 0.1; done
  if dev_app_running; then
    echo "Quit the separately running CraDev before rebuilding its app bundle." >&2
    return 1
  fi
  if needs_bootstrap; then bootstrap || return 1; fi
  for entry in "${HELPERS[@]+"${HELPERS[@]}"}"; do
    local ns="${entry%%|*}"
    local helper="$APP/Contents/Frameworks/$NAME Helper$ns.app"
    if ! cmp -s "$bin/CraHelper" "$helper/Contents/MacOS/$NAME Helper$ns"; then
      cp "$bin/CraHelper" "$helper/Contents/MacOS/$NAME Helper$ns" || return 1
      sign_helper "$helper" || return 1
    fi
  done
  cp "$bin/Cra" "$APP/Contents/MacOS/$NAME" || return 1
  cp "$bin/CraPluginHost" "$APP/Contents/MacOS/CraPluginHost" || return 1
  codesign --force --sign - "$APP/Contents/MacOS/CraPluginHost" || return 1
  # The Dock tile plug-in Info.plist names (NSDockTilePlugIn), as scripts/build.sh puts it together.
  local dock="$APP/Contents/PlugIns/CraDockTile.docktileplugin"
  mkdir -p "$dock/Contents/MacOS"
  cp "$bin/libCraDockTile.dylib" "$dock/Contents/MacOS/CraDockTile" || return 1
  sed -e "s/__VERSION__/0.0.0-dev/" -e "s/__BUILD__/0/" resources/DockTile-Info.plist > "$dock/Contents/Info.plist"
  codesign --force --sign - "$dock" || return 1
  [ -f resources/Cra.sdef ] && cp resources/Cra.sdef "$APP/Contents/Resources/Cra.sdef"
  # The composed icons' bundles in app-icons, and the pictures of those without a committed one, are built by
  # scripts/compile-layered-app-icons.sh, not kept in resources (#1399): the copy from resources leaves them be, and
  # they are copied in after it, compiled the first time and when the icons change. Without them most of
  # Settings ▸ Icon's pairs have no picture in CraDev. Skipped on made-up binaries (scripts/test-dev-app.sh), and a
  # Mac that can't compile them still gets its CraDev.
  local layered=""
  if [ -z "${CRA_DEV_BIN:-}" ] && [ -d resources/app-icons ]; then
    layered="$(scripts/layered-app-icons.sh)" ||
      { echo "dev.sh: the composed icons weren't built; Settings ▸ Icon has the committed ones only" >&2; layered=""; }
  fi
  local built=(--exclude '*.prefPane') id
  for id in $(python3 scripts/make-layered-app-icons.py --list); do
    if [ -e "resources/app-icons/$id.png" ]; then built+=(--exclude "/$id-glass.png"); else built+=(--exclude "/$id.png"); fi
  done
  for d in web brand blocklist browsers app-icons licenses fonts live-folder-plugins; do
    if [ -d "resources/$d" ]; then
      if [ "$d" = app-icons ]; then
        rsync -a --delete "${built[@]}" "resources/$d/" "$APP/Contents/Resources/$d/" || return 1
        if [ -n "$layered" ]; then
          rsync -a "$layered/" "$APP/Contents/Resources/$d/" || return 1
        fi
      else
        rsync -a --delete "resources/$d/" "$APP/Contents/Resources/$d/" || return 1
      fi
    fi
  done
  codesign --force --sign - --entitlements resources/Cra.entitlements "$APP"
}

stop() {
  [ -n "$PID" ] || return 0
  if kill -0 "$PID" 2>/dev/null; then
    kill -TERM "$PID" 2>/dev/null || true
    for _ in $(seq 50); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$PID" 2>/dev/null || true
  fi
  wait "$PID" 2>/dev/null || true
  PID=""
}

launch() {
  "$APP/Contents/MacOS/$NAME" &
  PID=$!
  echo "▶ $NAME running (pid $PID, profile $CRA_DATA_DIR)"
}

changed() {
  [ "$FETCH" -nt "$STAMP" ] || [ scripts/fetch-sparkle.sh -nt "$STAMP" ] || \
  [ -n "$(find Sources Packages/CraCore/Sources resources Package.swift -newer "$STAMP" -type f \
          \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.h' -o -path 'resources/*' \) \
          -print -quit 2>/dev/null)" ]
}

trap 'stop; exit 0' INT TERM
trap stop EXIT

if dev_app_running; then
  echo "Quit the separately running CraDev before rebuilding its app bundle." >&2
  exit 1
fi
if [ "$MODE" = --bundle ]; then
  build && echo "Built $APP"
  exit $?
fi
if build; then
  launch
else
  [ "$MODE" = --once ] && exit 1
  echo "✗ Build failed; fix it and save to retry."
fi
if [ "$MODE" = --once ]; then wait "$PID"; exit 0; fi

echo "Watching Sources/, Packages/CraCore/Sources/ and resources/ (Ctrl-C to quit)"
while true; do
  sleep 0.4
  changed || continue
  sleep 0.2  # let editors finish multi-file saves
  echo "↻ Change detected, rebuilding..."
  start=$(date +%s)
  if build; then
    launch
    echo "✓ Relaunched in $(( $(date +%s) - start ))s"
  else
    echo "✗ Rebuild failed; fix the error and save to retry."
  fi
done
