# Sourced by scripts/build.sh and scripts/dev.sh for debug builds: `slim_app_module` exports SWIFT_EXEC so the
# compile skips most of the Cra module's emit-module job, the long pole of every incremental build.
#
# Each build of the Cra target runs one job that type-checks every declaration in all of Sources/Cra to write
# Cra.swiftmodule (85 G instructions, about 10 s on an idle M2 Max), next to the compile jobs of the files that
# changed (17-40 G for most files). Nothing imports Cra: it is the executable, the harnesses compile its sources
# themselves, and the tests import CraCore. So that job can write a module without Cra's internal declarations or
# function bodies: -experimental-skip-all-function-bodies -experimental-lazy-typecheck
# -experimental-skip-non-exportable-decls, without -enable-testing, take it to 5 G (about 1 s). The binary comes
# from the compile jobs, which run as before.
#
# Neither SwiftPM nor Swift Build passes flags to one job only, so this builds build/slim-module.xctoolchain: Xcode's
# toolchain, linked file by file, whose swift-frontend (scripts/slim-app-module-frontend) changes that one job and
# runs every other as it came. Swift Build runs the swift-frontend beside SWIFT_EXEC, and SwiftPM takes SWIFT_EXEC
# from the environment (a symlink it would resolve back to Xcode's, so swiftc is a script).
#
#   CRA_FULL_MODULE=1   build the whole module, as before (LLDB's `po` on Cra's own types needs it). Switching
#                       either way changes the compiler's path, so the next build compiles everything once.
# This file, for the maker that runs under the lock below.
SLIM_APP_MODULE_SH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/slim-app-module.sh"

slim_app_module() {
  [ "${CRA_FULL_MODULE:-}" = 1 ] && return 0
  local real
  real="$(cd "$(dirname "$(xcrun -f swiftc)")/../.." && pwd -P)" || return 0
  local tc="$ROOT/build/slim-module.xctoolchain"  # the suffix: scripts/check-load-paths.sh --strip drops its rpath
  local stamp="$real $(cksum < "$ROOT/scripts/slim-app-module-frontend") $(stat -f %m "$real/usr/bin" 2>/dev/null)"
  if [ "$(cat "$tc/.stamp" 2>/dev/null)" != "$stamp" ]; then
    # One maker at a time: test.sh runs CraCore's suite, the test runner and dev.sh side by side, and on a fresh
    # checkout each made it, taking the folder away from another's compile. The others wait, then find it made.
    mkdir -p "$ROOT/build"
    lockf -k "$ROOT/build/.slim-module.lock" /bin/bash -c '
      [ "$(cat "$2/.stamp" 2>/dev/null)" = "$3" ] && exit 0
      ROOT="$4"; source "$5"; slim_app_module_toolchain "$1" "$2" "$3"' \
      _ "$real" "$tc" "$stamp" "$ROOT" "$SLIM_APP_MODULE_SH" ||
      { echo "slim-app-module: no toolchain at $tc, building the whole module" >&2; return 0; }
  fi
  export SWIFT_EXEC="$tc/usr/bin/swiftc"
}

# slim_app_module_toolchain <real toolchain> <dir> [stamp]: <dir> links every file of <real>, but usr/bin/swift-frontend
# is scripts/slim-app-module-frontend (told where the real one is) and usr/bin/swiftc a script that runs the real one.
# It is made beside <dir> and moved in whole, with its stamp, so a reader never finds half of one.
slim_app_module_toolchain() {
  local real="$1" tc="$2" stamp="${3:-}" f
  [ -x "$real/usr/bin/swift-frontend" ] || return 1
  rm -rf "$tc.new" && mkdir -p "$tc.new/usr/bin" || return 1
  for f in "$real"/*; do [ "${f##*/}" = usr ] || ln -s "$f" "$tc.new/"; done
  for f in "$real"/usr/*; do [ "${f##*/}" = bin ] || ln -s "$f" "$tc.new/usr/"; done
  for f in "$real"/usr/bin/*; do ln -s "$f" "$tc.new/usr/bin/"; done
  rm "$tc.new/usr/bin/swift-frontend" "$tc.new/usr/bin/swiftc"
  # Its own identifier: Xcode's would make two toolchains claim one name.
  rm -f "$tc.new/ToolchainInfo.plist"
  [ -f "$real/ToolchainInfo.plist" ] && cp "$real/ToolchainInfo.plist" "$tc.new/" &&
    plutil -replace Identifier -string dk.kildahl.cra.slim-module "$tc.new/ToolchainInfo.plist"
  sed "s|^REAL=.*|REAL=\"$real/usr/bin/swift-frontend\"|" "$ROOT/scripts/slim-app-module-frontend" > "$tc.new/usr/bin/swift-frontend"
  printf '#!/bin/bash\nexec "%s/usr/bin/swiftc" "$@"\n' "$real" > "$tc.new/usr/bin/swiftc"
  chmod +x "$tc.new/usr/bin/swift-frontend" "$tc.new/usr/bin/swiftc"
  [ -z "$stamp" ] || printf '%s\n' "$stamp" > "$tc.new/.stamp"
  rm -rf "$tc" && mv "$tc.new" "$tc"
}
