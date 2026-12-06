#!/bin/bash
# scripts/install-app.sh (build.sh's CRA_INSTALL_DIR): a first copy, a second over it that keeps the folder and drops
# what the new build no longer has, and a folder that already holds the app (CRA_INSTALL_DIR=build, also through a
# symlink), which used to delete the app it copied from (PR #1264).
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "Install app: $*" >&2; exit 1; }
mkdir -p "$T/build/Cra.app/Contents/MacOS"
echo one > "$T/build/Cra.app/Contents/MacOS/Cra"
echo old > "$T/build/Cra.app/Contents/stale"

scripts/install-app.sh "$T/build/Cra.app" "$T/Apps"
[ "$(cat "$T/Apps/Cra.app/Contents/MacOS/Cra")" = one ] || fail "the first copy didn't get the app"
inode="$(stat -f %i "$T/Apps/Cra.app")"

echo two > "$T/build/Cra.app/Contents/MacOS/Cra"
rm "$T/build/Cra.app/Contents/stale"
scripts/install-app.sh "$T/build/Cra.app" "$T/Apps"
[ "$(cat "$T/Apps/Cra.app/Contents/MacOS/Cra")" = two ] || fail "a second copy didn't get the new build"
[ ! -e "$T/Apps/Cra.app/Contents/stale" ] || fail "a file the new build doesn't have stayed in the copy"
[ "$(stat -f %i "$T/Apps/Cra.app")" = "$inode" ] || fail "the copy's folder was replaced, not kept"

scripts/install-app.sh "$T/build/Cra.app" "$T/build" || fail "installing into the app's own folder failed"
[ "$(cat "$T/build/Cra.app/Contents/MacOS/Cra" 2>/dev/null)" = two ] || fail "installing into the app's own folder deleted it"
ln -s "$T/build" "$T/link"
scripts/install-app.sh "$T/build/Cra.app" "$T/link" || fail "installing through a symlink to the app's folder failed"
[ "$(cat "$T/build/Cra.app/Contents/MacOS/Cra" 2>/dev/null)" = two ] || fail "installing through a symlink to the app's folder deleted it"
echo "Install app: copied, copied again in place, and left alone in its own folder (also through a symlink)"
