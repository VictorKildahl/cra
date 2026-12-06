#!/bin/bash
# Copies a built app into a folder, as build.sh's CRA_INSTALL_DIR does:
#   scripts/install-app.sh <App.app> <dir>      → <dir>/<App.app's name>
# An existing copy keeps its folder (LaunchServices otherwise launches duplicate instances) and gets the new
# Contents, as APFS clones where it can. A folder that already holds the app is left alone: replacing its Contents
# would delete what it copies from (PR #1264). scripts/test-install-app.sh tests it.
set -euo pipefail
src="${1:?usage: install-app.sh <App.app> <dir>}"
dir="${2:?usage: install-app.sh <App.app> <dir>}"
mkdir -p "$dir"
dest="$dir/$(basename "$src")"
[ "$src" -ef "$dest" ] && exit 0
clone_tree() { cp -cRp "$1" "$2" 2>/dev/null || ditto "$1" "$2"; }
if [ -d "$dest" ]; then
  rm -rf "$dest/Contents"
  clone_tree "$src/Contents" "$dest/Contents"
else
  clone_tree "$src" "$dest"
fi
