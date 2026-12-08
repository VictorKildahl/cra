#!/bin/bash
# Load paths that point outside an app bundle and the system: an LC_RPATH, or a library loaded by an absolute path
# that isn't /usr/lib or /System (a toolchain on the build Mac, a Homebrew prefix). Such a path doesn't exist on the
# user's Mac. SwiftPM links Cra's own binaries with an rpath into the toolchain that built them
# (/Applications/Xcode….app/…/usr/lib/swift-6.2/macosx, for back-deployed Swift libraries Cra doesn't load), and
# Sparkle loads through @rpath, so that path came first: syspolicy_check called it a fatal "Bad Load Command" and
# macOS's malware check failed on Intel Macs (GitHub #720, 0.1.54). Xcode 27's SwiftPM also adds an rpath to its
# build folder's PackageFrameworks (build/swiftpm-…/Products/Debug/PackageFrameworks), where Cra loads nothing from.
#   scripts/check-load-paths.sh <App.app>          fails, naming each such path
#   scripts/check-load-paths.sh --strip <file>…    deletes toolchain and build-folder rpaths from those Mach-O files (before signing)
# scripts/build.sh strips Cra's binaries and checks the bundle on every build; scripts/test-load-paths.sh tests both.
set -euo pipefail
LINKS="$(mktemp -d)"
trap 'rm -rf "$LINKS"' EXIT
# Every LC_RPATH of each file (with `all`, every loaded library's path too), whole (spaces too: "path /Applications/Xcode
# 26.app/…"), as "<n><tab><path>", n the file's place among the arguments. One otool reads them all: one for each file
# was most of this script's time on every build. It reads links named by number: otool reads "name(member)" as an
# archive member, and Chrome's helpers end in "(Alerts)", "(GPU)".
paths() {
  local want="$1" n=0 f
  shift
  local links=()
  for f in "$@"; do
    [[ "$f" == /* ]] || f="$PWD/$f"
    ln -sf "$f" "$LINKS/$n"
    links+=("$LINKS/$n")
    n=$((n + 1))
  done
  otool -l "${links[@]}" | awk -v want="$want" -v links="$LINKS/" '
    index($0, links) == 1 && /:$/ { n = substr($0, length(links) + 1); sub(/( \(architecture [^)]*\))?:$/, "", n); next }
    /cmd LC_RPATH/ || (want == "all" && /cmd LC_(LOAD|LOAD_WEAK|REEXPORT|LAZY_LOAD)_DYLIB/) {
      getline; getline; sub(/^ *(path|name) /, ""); sub(/ \(offset [0-9]+\)$/, ""); print n "\t" $0 }'
}

if [ "${1:-}" = --strip ]; then
  shift
  files=()
  for f in "$@"; do [ -f "$f" ] && files+=("$f"); done
  [ "${#files[@]}" != 0 ] || exit 0
  # One install_name_tool for each file that has any to delete (a universal file lists each once per architecture).
  current="" args=()
  while IFS=$'\t' read -r n rpath; do
    if [ "$n" != "$current" ]; then
      [ "${#args[@]}" = 0 ] || install_name_tool "${args[@]}" "${files[$current]}"
      current="$n" args=()
    fi
    args+=(-delete_rpath "$rpath")
  done < <(paths rpaths "${files[@]}" | awk '!seen[$0]++' | grep -E '\.xctoolchain|/Xcode[^/]*\.app/|/PackageFrameworks/?$' || true)
  [ "${#args[@]}" = 0 ] || install_name_tool "${args[@]}" "${files[$current]}"
  exit 0
fi

APP="$(cd "${1:?usage: check-load-paths.sh <App.app> | --strip <file>…}" && pwd)"
files=()
while IFS= read -r -d '' f; do files+=("$f"); done < <("$(dirname "$0")/macho-files.sh" "$APP" \( -perm -u+x -o -name '*.dylib' \))
bad=0
if [ "${#files[@]}" != 0 ]; then
  while IFS=$'\t' read -r n p; do
    case "$p" in
      ''|@*|/usr/lib/*|/System/*) ;;
      *) echo "${files[$n]#"$APP"/} points outside the app: $p" >&2; bad=1 ;;
    esac
  done < <(paths all "${files[@]}")
fi
[ "$bad" = 0 ] || { echo "Load paths outside $APP (GitHub #720)" >&2; exit 1; }
