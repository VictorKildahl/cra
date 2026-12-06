# Sourced by a harness that compiles app files on top of CraCore (not a harness itself: no `test-`).
#
# Builds CraCore once as a library, libCraCore.dylib and its module, with the harness's
# CRA_TEST_SWIFTC_FLAGS (coverage, a sanitizer), and keeps it under build/harness-cracore/, keyed
# on CraCore's sources, those flags and the compiler. The next harness, and the next run, link it
# instead of compiling CraCore's 370 files again: that was most of every such harness's time.
#
# After sourcing, "${CRACORE[@]}" goes on the harness's swiftc line in place of CraCore's sources.
# It links the library, adds Sources/Cra/App/CraCoreExports.swift (so app files see CraCore as they
# do in the app) and passes -j, so swiftc compiles on every core. With CRA_TEST_KEEP set, the
# library is kept next to the test binaries, for coverage.py's llvm-cov.

cracore_build() {
  local root jobs build_jobs flags tag key cache dir tmp live f
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  jobs="${CRA_SWIFTC_JOBS:-$(sysctl -n hw.ncpu)}"
  build_jobs="${CRA_CRACORE_BUILD_JOBS:-$jobs}"
  flags="${CRA_TEST_SWIFTC_FLAGS:-}"
  local sources=("$root"/Packages/CraCore/Sources/CraCore/*.swift "$root"/Packages/CraCore/Sources/CraCore/Perf/*.swift "$root"/Packages/CraCore/Sources/CraCore/Mobile/*.swift)
  tag="$(printf '%s\n' "$flags" "$(xcrun swiftc --version 2>&1)" | shasum | cut -c1-12)"
  key="$({ printf '%s\n' "${sources[@]#"$root"/}"; cat "${sources[@]}"; } | shasum | cut -c1-12)"
  cache="$root/build/harness-cracore"
  dir="$cache/$tag-$key"
  if [ ! -f "$dir/libCraCore.dylib" ]; then
    mkdir -p "$cache"
    tmp="$(mktemp -d "$cache/.building.XXXXXX")"
    echo "Building CraCore for the harnesses (again only when it changes)" >&2
    # $flags unquoted on purpose: it is a list of swiftc flags, as on every harness's line.
    # shellcheck disable=SC2086
    if ! xcrun swiftc -swift-version 5 -parse-as-library $flags -j "$build_jobs" \
        -emit-library -emit-module -module-name CraCore -emit-module-path "$tmp/CraCore.swiftmodule" \
        -Xlinker -install_name -Xlinker @rpath/libCraCore.dylib \
        "${sources[@]}" -o "$tmp/libCraCore.dylib"; then
      rm -rf "$tmp"
      return 1
    fi
    # The older CraCore built with these flags; never this one, which a harness started alongside
    # may have put in place and be linking or running against right now.
    for old in "$cache/$tag"-*; do [ "$old" = "$dir" ] || rm -rf "$old"; done
    # Another harness got there first: keep its copy (mv onto a folder would move this one inside it).
    if [ -d "$dir" ]; then rm -rf "$tmp"; else mv "$tmp" "$dir" 2>/dev/null || rm -rf "$tmp"; fi
  fi
  # Harnesses compile against live-<flags>, which holds this library under one path whatever CraCore's sources are.
  # scripts/harness-cache/xcrun keys a Swift library by its module, so a harness compiled before is used again when
  # only the insides of CraCore's functions changed (most changes to it), and it loads this library when it runs.
  # Each file is renamed into place: a harness still running keeps the copy it opened.
  live="$cache/live-$tag"
  mkdir -p "$live"
  for f in libCraCore.dylib CraCore.swiftmodule CraCore.swiftdoc CraCore.abi.json CraCore.swiftsourceinfo; do
    if [ -f "$dir/$f" ] && ! cmp -s "$dir/$f" "$live/$f"; then
      cp "$dir/$f" "$live/.$f.$$"
      mv -f "$live/.$f.$$" "$live/$f"
    fi
  done
  CRACORE=(-j "$jobs" -I "$live" -L "$live" -lCraCore
           -Xlinker -rpath -Xlinker "$live" -Xlinker -rpath -Xlinker @executable_path
           "$root/Sources/Cra/App/CraCoreExports.swift")
  [ -z "${CRA_TEST_KEEP:-}" ] || cp "$live/libCraCore.dylib" "$CRA_TEST_KEEP/"
}

cracore_build
