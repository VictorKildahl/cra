#!/bin/bash
# Keeps build/layered-app-icons current and prints its path: the bundles and pictures of the icons Settings ▸ Icon
# composes from a mark and a background (scripts/compile-layered-app-icons.sh, GitHub #1399), for scripts/build.sh and
# scripts/dev.sh to copy into the app. All are made from the two hand-made icons, so the stamp reads those, every
# script involved, and which pictures are committed; they are compiled again only when one of them changed.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="build/layered-app-icons"
STAMP="$({ cat "$(xcode-select -p)/../version.plist" 2>/dev/null; sw_vers -productVersion; printf '%s\n' "${CRA_RELEASE:-}"; \
  find resources/AppIcon.icon resources/AppIcon-Original.icon -type f | sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done; \
  ls resources/app-icons; \
  cat scripts/make-layered-app-icons.py scripts/compile-layered-app-icons.sh scripts/render-icon-as-macos.sh \
    scripts/icon-without-macos27-features.py; } | shasum | cut -c1-16)"
if [ "$(cat "$OUT/.stamp" 2>/dev/null)" != "$STAMP" ]; then
  rm -rf "$OUT"
  scripts/compile-layered-app-icons.sh "$OUT" > /dev/null
  printf '%s\n' "$STAMP" > "$OUT/.stamp"
fi
echo "$OUT"
