#!/bin/bash
# Tests scripts/slim-app-module.sh and scripts/slim-app-module-frontend: only the emit-module jobs of the Cra executable
# and of CraCore's tests change, every other job runs as it came, the toolchain links the real one, and scripts/check-load-paths.sh --strip
# drops the rpath the link step gives its folder.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$PWD"
TMP="$(mktemp -d /tmp/cra-slim-module.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
fails=0 checks=0
check() { checks=$((checks + 1)); if eval "$2"; then :; else echo "FAIL: $1"; fails=$((fails + 1)); fi; }

# A toolchain whose swift-frontend and swiftc write down what they were run with.
FAKE="$TMP/Fake.xctoolchain"
mkdir -p "$FAKE/usr/bin" "$FAKE/usr/lib/swift"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>Identifier</key><string>com.example.fake</string></dict></plist>\n' > "$FAKE/ToolchainInfo.plist"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/frontend-args"\n' "$TMP" > "$FAKE/usr/bin/swift-frontend"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/swiftc-args"\n' "$TMP" > "$FAKE/usr/bin/swiftc"
printf '#!/bin/bash\n' > "$FAKE/usr/bin/swift-driver"
chmod +x "$FAKE"/usr/bin/*

ROOT="$REPO"
source scripts/slim-app-module.sh
TC="$TMP/build/slim-module.xctoolchain"
slim_app_module_toolchain "$FAKE" "$TC"

run() { rm -f "$TMP/frontend-args"; "$TC/usr/bin/swift-frontend" "$@"; }
has() { grep -qx -- "$1" "$TMP/frontend-args"; }
SKIP=-experimental-skip-non-inlinable-function-bodies-without-types

run -frontend -emit-module $SKIP -module-name Cra -enable-testing a.swift b.swift -o Cra.swiftmodule
check "Cra's emit-module job drops -enable-testing" '! has -enable-testing'
check "and the driver's own body-skipping flag" "! has $SKIP"
check "and skips all bodies, lazily, without internal declarations" \
  'has -experimental-skip-all-function-bodies && has -experimental-lazy-typecheck && has -experimental-skip-non-exportable-decls'
check "and keeps everything else, in order" '[ "$(grep -v -- -experimental "$TMP/frontend-args" | tr "\n" " ")" = "-frontend -emit-module -module-name Cra a.swift b.swift -o Cra.swiftmodule " ]'

# Nothing imports CraCore's test module either: its emit-module job was 24 of the 35 s CraCore's tests took to build on a
# fresh clone with the last run's .build (CI, 8 Dec 2026). The tests are found in the objects, not the module.
run -frontend -emit-module $SKIP -module-name CraCoreTests -enable-testing t.swift -o CraCoreTests.swiftmodule
check "CraCoreTests' emit-module job is slim too" \
  '! has -enable-testing && ! has $SKIP && has -experimental-skip-all-function-bodies && has -experimental-skip-non-exportable-decls'

run -frontend -emit-module $SKIP -module-name CraCore -enable-testing a.swift -o CraCore.swiftmodule
check "CraCore's module, which Cra imports, is written whole" 'has -enable-testing && has $SKIP && ! has -experimental-skip-all-function-bodies'

run -frontend -c -primary-file a.swift b.swift -module-name Cra -enable-testing -o a.o
check "Cra's compile jobs, which make the binary, run as they came" \
  '[ "$(tr "\n" " " < "$TMP/frontend-args")" = "-frontend -c -primary-file a.swift b.swift -module-name Cra -enable-testing -o a.o " ]'

run -frontend -emit-module -module-name Cra -enable-testing a.swift -o Cra.swiftmodule
check "an emit-module job without the driver's skipping flag (a whole-module build) runs as it came" 'has -enable-testing && ! has -experimental-lazy-typecheck'

rm -f "$TMP/swiftc-args"; "$TC/usr/bin/swiftc" -print-target-info
check "swiftc is a script that runs the real one" '[ ! -L "$TC/usr/bin/swiftc" ] && grep -qx -- -print-target-info "$TMP/swiftc-args"'
check "every other tool and folder links the real toolchain's" \
  '[ "$(readlink "$TC/usr/bin/swift-driver")" = "$FAKE/usr/bin/swift-driver" ] && [ "$(readlink "$TC/usr/lib")" = "$FAKE/usr/lib" ]'
check "the toolchain has an identifier of its own" \
  '[ "$(plutil -extract Identifier raw "$TC/ToolchainInfo.plist")" = dk.kildahl.cra.slim-module ]'

# slim_app_module itself, on this Mac's toolchain, in a scratch ROOT.
mkdir -p "$TMP/root/scripts"
cp scripts/slim-app-module-frontend "$TMP/root/scripts/"
ROOT="$TMP/root"
(unset SWIFT_EXEC; CRA_FULL_MODULE=1 slim_app_module; [ -z "${SWIFT_EXEC:-}" ]) && full=1 || full=0
check "CRA_FULL_MODULE=1 leaves the compiler alone" '[ $full = 1 ]'
unset SWIFT_EXEC
slim_app_module
check "otherwise SWIFT_EXEC is the slim toolchain's swiftc" '[ "$SWIFT_EXEC" = "$TMP/root/build/slim-module.xctoolchain/usr/bin/swiftc" ] && [ -x "$SWIFT_EXEC" ]'
REAL_FRONTEND="$(cd "$(dirname "$(xcrun -f swiftc)")" && pwd -P)/swift-frontend"
check "its swift-frontend runs this Mac's" 'grep -qx "REAL=\"$REAL_FRONTEND\"" "$TMP/root/build/slim-module.xctoolchain/usr/bin/swift-frontend"'
touch "$TMP/root/build/slim-module.xctoolchain/kept"
slim_app_module
check "and is made once, not on every build" '[ -f "$TMP/root/build/slim-module.xctoolchain/kept" ]'

# test.sh runs CraCore's suite, the test runner and dev.sh side by side, and on a fresh checkout each made the toolchain:
# one took away the folder another's swift test was compiling with (8 Dec: CraCore failed with "unableToFind(tool:
# swift)", and the test runner found no SWIFT_EXEC). Callers at once each get it, and it stays while they use it.
rm -rf "$TMP/root/build"
SLIM="$TMP/root/build/slim-module.xctoolchain"
for i in 1 2 3 4 5 6 7 8; do
  (unset SWIFT_EXEC; slim_app_module 2>/dev/null; printf '%s\n' "${SWIFT_EXEC:-none}" > "$TMP/race-$i"
   for _ in $(seq 40); do [ -e "$SLIM/usr/bin/swift-driver" ] || echo gone >> "$TMP/race-$i"; done) &
done
wait
check "callers at once each get the toolchain" '! grep -qx none "$TMP"/race-*'
check "none loses it while the others make theirs" '! grep -qx gone "$TMP"/race-*'
check "and it is whole, with nothing left beside it" \
  '[ -x "$SLIM/usr/bin/swiftc" ] && [ -L "$SLIM/usr/bin/swift-driver" ] && [ -s "$SLIM/.stamp" ] && [ -z "$(ls -d "$SLIM".?* 2>/dev/null)" ]'

# On the real compiler: Cra's module comes out without its internal declarations and still compiles.
printf 'struct Inner { var a = 1; func f() -> Int { a + 1 } }\nlet x = Inner().f()\n' > "$TMP/main.swift"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
emit() { "$1" -frontend -emit-module $SKIP -module-name Cra -enable-testing -sdk "$SDK" "$TMP/main.swift" -o "$2"; }
emit "$REAL_FRONTEND" "$TMP/full.swiftmodule"
emit "$TMP/root/build/slim-module.xctoolchain/usr/bin/swift-frontend" "$TMP/slim.swiftmodule"
check "the real compiler writes the slim module" '[ -s "$TMP/slim.swiftmodule" ] && [ $(stat -f%z "$TMP/slim.swiftmodule") -lt $(stat -f%z "$TMP/full.swiftmodule") ]'

# The link step gives the toolchain's folder an rpath; scripts/check-load-paths.sh --strip drops it, as Xcode's.
printf 'int main(void) { return 0; }\n' > "$TMP/m.c"
xcrun clang "$TMP/m.c" -o "$TMP/m" -Wl,-rpath,"$TMP/root/build/slim-module.xctoolchain/usr/lib/swift-6.2/macosx" -Wl,-rpath,@executable_path/../Frameworks
scripts/check-load-paths.sh --strip "$TMP/m" >/dev/null 2>&1
check "check-load-paths.sh --strip drops the slim toolchain's rpath" \
  '! otool -l "$TMP/m" | grep -q slim-module.xctoolchain && otool -l "$TMP/m" | grep -q "@executable_path/../Frameworks"'

[ $fails = 0 ] || { echo "Slim app module: $fails of $checks checks failed"; exit 1; }
echo "Slim app module: $checks checks passed"
