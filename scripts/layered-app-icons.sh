#!/bin/bash
# Keeps the bundles and pictures of the icons Settings ▸ Icon composes from a mark and a background
# (scripts/compile-layered-app-icons.sh, GitHub #1399) in build/layered-app-icons/<stamp> and prints that folder's path,
# for scripts/build.sh and scripts/dev.sh to copy into the app. All are made from the two hand-made icons, so the stamp
# reads those, every script involved, and which pictures are committed; they are compiled again only when one of them
# changed. scripts/test-layered-app-icons.sh checks the same folder, and CI keeps it between runs.
# dev.sh and build.sh can run at once, and both used to delete and rebuild one shared folder, so one could copy a
# folder the other was halfway through compiling. A stamp's folder is now built aside and renamed into place whole, and
# never changed after: a caller copies from a folder that is complete and stays so. Two callers that both found no
# folder both compile, and the second keeps the first one's.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="build/layered-app-icons"
STAMP="$({ cat "$(xcode-select -p)/../version.plist" 2>/dev/null; sw_vers -productVersion; printf '%s\n' "${CRA_RELEASE:-}"; \
  find resources/AppIcon.icon resources/AppIcon-Original.icon -type f | sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done; \
  ls resources/app-icons; \
  cat scripts/make-layered-app-icons.py scripts/compile-layered-app-icons.sh scripts/render-icon-as-macos.sh \
    scripts/icon-without-macos27-features.py; } | shasum | cut -c1-16)"
# --stamp: only the stamp, for CI to key its cache of build/layered-app-icons on (.github/workflows/ci.yml).
[ "${1:-}" != --stamp ] || { echo "$STAMP"; exit 0; }
OUT="$ROOT/$STAMP"
# The folder as this script kept it before stamps had folders of their own: the icons right in it, beside a .stamp.
[ ! -f "$ROOT/.stamp" ] || rm -rf "$ROOT"
mkdir -p "$ROOT"
if [ -d "$OUT" ]; then
  # Marks it in use, so the clean-up below leaves it to a caller that is still copying from it.
  touch "$OUT"
else
  BUILD="$(mktemp -d "$ROOT/.build.XXXXXX")"
  trap 'rm -rf "$BUILD"' EXIT
  scripts/compile-layered-app-icons.sh "$BUILD" > /dev/null
  # rename(2) puts a folder in place whole, and fails if another caller's is there already (mv would move it inside).
  python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$BUILD" "$OUT" 2> /dev/null || [ -d "$OUT" ]
fi
# Other stamps' folders, and builds that died, once nothing has used them for an hour.
find "$ROOT" -mindepth 1 -maxdepth 1 ! -name "$STAMP" -mmin +60 -exec rm -rf {} + 2> /dev/null || true
echo "$OUT"
