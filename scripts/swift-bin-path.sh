# Sourced by scripts/build.sh and scripts/dev.sh: swift_bin_path <swift build arguments>... prints SwiftPM's
# --show-bin-path for this package and those arguments. SwiftPM is asked (about 1 s, a second package load) once per
# Xcode and arguments, and its answer kept in build/swift-bin-paths/<key>; a kept path that's gone is asked again.
# Asked, never guessed: with --arch, Xcode 27's products are in <scratch>/out/Products/<Config>, not the
# <arch>-apple-macosx folder older toolchains used (scripts/lint.py swiftpm-bin-guess).
swift_bin_path() {
  local dev key file path
  dev="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null)}"
  if [ -z "$dev" ] || [ ! -f "$dev/../version.plist" ]; then
    swift build "$@" --show-bin-path
    return
  fi
  key="$({ printf '%s\n' "$dev" "${TOOLCHAINS:-}" "$PWD" "$@"; cat "$dev/../version.plist"; } | shasum | cut -c1-16)"
  file="build/swift-bin-paths/$key"
  path="$(cat "$file" 2>/dev/null || true)"
  if [ -z "$path" ] || [ ! -d "$path" ]; then
    path="$(swift build "$@" --show-bin-path)" || return 1
    mkdir -p build/swift-bin-paths
    printf '%s\n' "$path" > "$file.$$" && mv "$file.$$" "$file"
  fi
  printf '%s\n' "$path"
}
