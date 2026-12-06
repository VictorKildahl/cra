#!/bin/bash
# The Mach-O files under a folder, NUL-separated, from one `file` call instead of one per file.
#   scripts/macho-files.sh <dir> [find tests…]    e.g. \( -perm -u+x -o -name '*.dylib' \)
# `file` pads its description after the tab, and a universal binary adds a "<path> (for architecture …):" line per
# slice, which names no file. scripts/build.sh (the notarization check) and scripts/check-load-paths.sh read it;
# scripts/test-macho-files.sh tests it.
set -eu
dir="${1:?usage: macho-files.sh <dir> [find tests…]}"
shift
find "$dir" -type f "$@" -print0 | xargs -0 file --separator $'\t' 2>/dev/null |
  while IFS=$'\t' read -r f desc; do
    case "$desc" in *Mach-O*) if [ -f "$f" ]; then printf '%s\0' "$f"; fi ;; esac
  done
