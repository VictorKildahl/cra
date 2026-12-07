#!/bin/bash
# scripts/harness-cache/xcrun, the compiler the harnesses get from scripts/suites.py: a compile identical to one before
# (compiler, arguments, the bytes of every file and search folder) gives back that binary; anything else compiles.
set -euo pipefail
cd "$(dirname "$0")/.."
SHIM="$PWD/scripts/harness-cache/xcrun"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export CRA_HARNESS_CACHE_DIR="$T/cache" CRA_HARNESS_CACHE_LOG="$T/log" CRA_HARNESS_INC_DIR="$T/inc"
# A run with the cache off (CRA_HARNESS_CACHE=0 scripts/test.sh) still tests it.
unset CRA_HARNESS_CACHE
fail() { echo "harness cache: $*" >&2; [ -f "$T/log" ] && sed 's/^/  log: /' "$T/log" >&2; exit 1; }
last() { tail -1 "$T/log" | cut -d' ' -f1; }
mkdir -p "$T/src/inc" "$T/a" "$T/b" "$T/c"
printf '#include <stdio.h>\n#include "v.h"\nint main(void) { printf("%%d\\n", V + W); return 0; }\n' > "$T/src/main.c"
echo '#define V 1' > "$T/src/inc/v.h"
cc() { "$SHIM" clang -DW=0 -I "$T/src/inc" "$T/src/main.c" -o "$1"; }

cc "$T/a/p"; [ "$(last)" = miss ] || fail "the first compile wasn't a miss"
[ "$("$T/a/p")" = 1 ] || fail "the first binary printed $("$T/a/p")"
# Another output folder (each harness has its own mktemp) is the same compile.
cc "$T/b/p"; [ "$(last)" = hit ] || fail "the same compile into another folder wasn't a hit"
[ "$("$T/b/p")" = 1 ] || fail "the cached binary printed $("$T/b/p")"
# A header in a search folder changes: compiles again.
echo '#define V 2' > "$T/src/inc/v.h"
cc "$T/c/p"; [ "$(last)" = miss ] || fail "a changed header in -I wasn't a miss"
[ "$("$T/c/p")" = 2 ] || fail "after the header changed, the binary printed $("$T/c/p")"
# The source changes: compiles again.
printf '#include <stdio.h>\n#include "v.h"\nint main(void) { printf("%%d\\n", V * 10 + W); return 0; }\n' > "$T/src/main.c"
cc "$T/a/p"; [ "$(last)" = miss ] && [ "$("$T/a/p")" = 20 ] || fail "a changed source wasn't compiled again"
# Another flag: compiles again.
"$SHIM" clang -DW=5 -I "$T/src/inc" "$T/src/main.c" -o "$T/a/q"
[ "$(last)" = miss ] && [ "$("$T/a/q")" = 25 ] || fail "another -D wasn't compiled again"
# A temporary folder the binary keeps (an rpath) or more outputs than -o: compiled, never cached.
"$SHIM" clang -I "$T/src/inc" -DW=0 "$T/src/main.c" -Xlinker -rpath -Xlinker "$T/a" -o "$T/b/r"
[ "$(last)" = skip ] && [ "$("$T/b/r")" = 20 ] || fail "an rpath into a temporary folder was cached"
# clang -c writes its one object; swiftc -c can write one a source.
"$SHIM" clang -I "$T/src/inc" -DW=0 -c "$T/src/main.c" -o "$T/b/main.o"
[ "$(last)" = miss ] && [ -s "$T/b/main.o" ] || fail "clang -c wasn't cached"
"$SHIM" clang -I "$T/src/inc" -DW=0 -c "$T/src/main.c" -o "$T/c/main.o"
[ "$(last)" = hit ] && cmp -s "$T/b/main.o" "$T/c/main.o" || fail "the same clang -c wasn't a hit"
echo 'let x = 1' > "$T/src/c.swift"
"$SHIM" swiftc -c "$T/src/c.swift" -o "$T/b/c.o"
[ "$(last)" = skip ] && [ -s "$T/b/c.o" ] || fail "swiftc -c was cached"
# An rpath into the repo's own build folder is fine, even when the checkout itself is under /tmp.
mkdir -p "$PWD/build/harness-cache-test.$$"
trap 'rm -rf "$T" "$PWD/build/harness-cache-test.$$"' EXIT
"$SHIM" clang -I "$T/src/inc" -DW=0 "$T/src/main.c" -Xlinker -rpath -Xlinker "$PWD/build/harness-cache-test.$$" -o "$T/a/r"
[ "$(last)" = miss ] || fail "an rpath into the repo's build folder wasn't cached ($(tail -1 "$T/log"))"
# Swift too.
echo 'print("swift", CommandLine.arguments.count)' > "$T/src/s.swift"
"$SHIM" swiftc "$T/src/s.swift" -o "$T/a/s"; [ "$(last)" = miss ] || fail "the first swiftc wasn't a miss"
"$SHIM" swiftc "$T/src/s.swift" -o "$T/b/s"; [ "$(last)" = hit ] || fail "the same swiftc wasn't a hit"
# Clang's module cache is scratch: another one is the same compile.
"$SHIM" swiftc -module-cache-path "$T/a/mc" "$T/src/s.swift" -o "$T/a/s2"; [ "$(last)" = miss ] || fail "-module-cache-path wasn't cached"
"$SHIM" swiftc -module-cache-path "$T/b/mc" "$T/src/s.swift" -o "$T/b/s2"; [ "$(last)" = hit ] || fail "another -module-cache-path wasn't a hit"
[ "$("$T/b/s")" = "swift 1" ] || fail "the cached Swift binary printed $("$T/b/s")"
# A stand-in library with its module (the harnesses' CraCEF): the module's files come back beside -emit-module-path, and
# a program linked to it, loading it from beside itself, is the same compile in any harness's folder.
mkdir -p "$T/m1" "$T/m2"
echo 'public func stub() -> Int { 7 }' > "$T/src/Stub.swift"
echo 'import Stub; print("stub", stub())' > "$T/src/use.swift"
stub() { "$SHIM" swiftc -emit-module -emit-library -module-name Stub "$T/src/Stub.swift" -o "$1/libStub.dylib" \
  -Xlinker -install_name -Xlinker @rpath/libStub.dylib -emit-module-path "$1/Stub.swiftmodule"; }
use() { "$SHIM" swiftc -I "$1" -L "$1" -lStub -Xlinker -rpath -Xlinker @executable_path "$T/src/use.swift" -o "$1/use"; }
stub "$T/m1"; [ "$(last)" = miss ] || fail "the first module compile wasn't a miss ($(tail -1 "$T/log"))"
use "$T/m1"; [ "$(last)" = miss ] && [ "$("$T/m1/use")" = "stub 7" ] || fail "the program on the stand-in didn't build"
stub "$T/m2"; [ "$(last)" = hit ] || fail "the same module compile into another folder wasn't a hit"
for f in libStub.dylib Stub.swiftmodule Stub.swiftdoc; do [ -s "$T/m2/$f" ] || fail "a hit left out $f"; done
use "$T/m2"; [ "$(last)" = hit ] || fail "the program on the restored module wasn't a hit ($(tail -1 "$T/log"))"
rm -rf "$T/m1"
[ "$("$T/m2/use")" = "stub 7" ] || fail "the cached program didn't load the library beside it"
# Only the library's insides change, not its module: the program on it is the same compile, and runs the new library.
mkdir -p "$T/m3" "$T/m4"
echo 'public func stub() -> Int { 8 }' > "$T/src/Stub.swift"
stub "$T/m3"; [ "$(last)" = miss ] || fail "a changed library wasn't compiled again"
use "$T/m3"; [ "$(last)" = hit ] || fail "a library whose module didn't change compiled its program again ($(tail -1 "$T/log"))"
[ "$("$T/m3/use")" = "stub 8" ] || fail "the program didn't run the changed library: $("$T/m3/use")"
# Its module changes: the program compiles again.
printf 'public func stub() -> Int { 8 }\npublic func other() -> Int { 9 }\n' > "$T/src/Stub.swift"
stub "$T/m4"; use "$T/m4"; [ "$(last)" = miss ] || fail "a changed module didn't compile its program again"
# Only the module changes, not the program's source: its incremental build compiles it again against the new module.
mkdir -p "$T/m5"
echo 'public func stub() -> String { "s" }' > "$T/src/Stub.swift"
stub "$T/m5"; use "$T/m5"
[ "$(last)" = miss ] && [ "$("$T/m5/use")" = "stub s" ] || fail "a program wasn't compiled again against its changed module: $("$T/m5/use" 2>&1)"
# The harnesses link CraCore from one folder whatever its sources, so its insides changing keeps their binaries.
source scripts/harness-cracore.sh
[[ "${CRACORE[3]}" == "$PWD/build/harness-cracore/live-"* ]] && [ "${CRACORE[5]}" = "${CRACORE[3]}" ] &&
  [ "${CRACORE[10]}" = "${CRACORE[3]}" ] && [ -s "${CRACORE[3]}/libCraCore.dylib" ] && [ -s "${CRACORE[3]}/CraCore.swiftmodule" ] ||
  fail "harness-cracore.sh's CraCore isn't in build/harness-cracore/live-*: ${CRACORE[*]}"
"$SHIM" swiftc -emit-module -emit-library -module-name Stub "$T/src/Stub.swift" -o "$T/m2/libStub2.dylib"
[ "$(last)" = skip ] || fail "-emit-module with no -emit-module-path, which writes beside -o, was cached"
# harness-cracore.sh builds CraCore incrementally, in a repo of its own here: after a change in one file, only that file
# compiles again, and a file whose date changed but not its bytes doesn't. While another build holds the folder, one
# compiles all of it, beside, and leaves the folder alone. The driver says what it compiles (-driver-show-incremental:
# an unchanged object isn't written again, so its date tells nothing).
R="$T/repo"; C="$R/Packages/CraCore/Sources/CraCore"
mkdir -p "$R/scripts" "$C/Perf" "$C/Mobile"
cp scripts/harness-cracore.sh "$R/scripts/"
echo 'public func one() -> Int { 1 }' > "$C/One.swift"
echo 'public func two() -> Int { 2 }' > "$C/Two.swift"
echo 'public func perf() -> Int { 3 }' > "$C/Perf/Perf.swift"
echo 'public func mobile() -> Int { 4 }' > "$C/Mobile/Mobile.swift"
cracore() {
  ( CRA_TEST_SWIFTC_FLAGS=-driver-show-incremental; source "$R/scripts/harness-cracore.sh" ) > "$T/cracore.log" 2>&1 ||
    fail "harness-cracore.sh failed: $(cat "$T/cracore.log")"
}
compiled() { grep -q "Queuing (initial):  {compile: $1.o <= $1.swift}" "$T/cracore.log"; }
skipped() { grep -q "Skipping input:  {compile: $1.o <= $1.swift}" "$T/cracore.log"; }
cracore
echo 'public func one() -> Int { 10 }' > "$C/One.swift"
cracore
compiled One || fail "the changed file wasn't compiled again: $(grep remark "$T/cracore.log")"
skipped Two || fail "a file that didn't change was compiled again: $(grep remark "$T/cracore.log")"
# A checkout, a rebase or CI's restored cache gives files new dates: the bytes decide.
touch -t 203001010000 "$C/One.swift"
echo 'public func two() -> Int { 20 }' > "$C/Two.swift"
cracore
compiled Two && skipped One || fail "a file with only a new date was compiled again: $(grep remark "$T/cracore.log")"
built() { ls "$R/build/harness-cracore" | grep -v -e '^inc-' -e '^live-'; }
before="$(built)"
inc="$(ls -d "$R"/build/harness-cracore/inc-*)"
mkdir "$inc.lock"; echo $$ > "$inc.lock/pid"
echo 'public func one() -> Int { 11 }' > "$C/One.swift"
cracore
! grep -q "Incremental compilation" "$T/cracore.log" || fail "a build used the incremental folder while another held it"
[ "$(built)" != "$before" ] && [ -s "$R/build/harness-cracore/$(built)/libCraCore.dylib" ] || fail "the build beside made no library"
rm -rf "$inc.lock"
# A miss compiles incrementally (build/harness-inc): each harness's folder is new and its sources may be in it, yet
# the second build, from another folder with one file changed, compiles only that file.
prog() {  # prog <folder> <a's value> [env...]: main.swift prints a(), b.swift is never changed
  mkdir -p "$1"
  echo "func a() -> Int { $2 }" > "$1/a.swift"
  echo 'func b() -> Int { 0 }' > "$1/b.swift"
  echo 'print(a() + b())' > "$1/main.swift"
  "$SHIM" swiftc -driver-show-incremental "$1/main.swift" "$1/a.swift" "$1/b.swift" -o "$1/p" > "$T/inc.log" 2>&1
}
queued() { grep -q "Queuing.*{compile: [^ ]*$1\.o <= $1\.swift}" "$T/inc.log"; }
skipped_inc() { grep -q "Skipping input:.*{compile: [^ ]*$1\.o <= $1\.swift}" "$T/inc.log"; }
folders() { ls "$T/inc" 2>/dev/null | grep -vc '\.lock$' || true; }
before="$(folders)"
prog "$T/i1" 1
[ "$(last)" = miss ] && [ "$("$T/i1/p")" = 1 ] || fail "the first incremental build didn't build ($(cat "$T/inc.log"))"
grep -q "Incremental compilation" "$T/inc.log" || fail "a miss wasn't compiled incrementally: $(cat "$T/inc.log")"
prog "$T/i2" 2
[ "$(last)" = miss ] && [ "$("$T/i2/p")" = 2 ] || fail "the changed program printed $("$T/i2/p")"
queued a && skipped_inc b || fail "a build from another folder compiled more than the changed file: $(grep -i 'queuing\|skipping' "$T/inc.log")"
[ "$(folders)" = $((before + 1)) ] || fail "each harness folder got an incremental folder of its own: $(ls "$T/inc")"
# A checkout under /tmp (a worktree in a scratch folder): a path into it isn't a temporary one.
mkdir -p "$T/checkout/scripts/harness-cache" "$T/checkout/src"
cp "$SHIM" "$T/checkout/scripts/harness-cache/xcrun"
echo 'print("in the checkout")' > "$T/checkout/src/main.swift"
CRA_HARNESS_INC_DIR="$T/inc-checkout" "$T/checkout/scripts/harness-cache/xcrun" swiftc -driver-show-incremental -I "$T/checkout/src" "$T/checkout/src/main.swift" \
  -o "$T/i1/checkout" > "$T/inc.log" 2>&1
grep -q "Incremental compilation" "$T/inc.log" && [ "$("$T/i1/checkout")" = "in the checkout" ] ||
  fail "a compile naming a checkout under /tmp wasn't incremental: $(cat "$T/inc.log")"
# Held by another compile: this one compiles whole beside it.
held="$(ls -td "$T"/inc/* | grep -v '\.lock$' | head -1)"
mkdir "$held.lock"; echo $$ > "$held.lock/pid"
prog "$T/i3" 3
! grep -q "Incremental compilation" "$T/inc.log" && [ "$("$T/i3/p")" = 3 ] || fail "a compile used the incremental folder another held"
# A lock its compile left behind (that process is gone) doesn't stop the next.
echo 999999 > "$held.lock/pid"
prog "$T/i4" 4
grep -q "Incremental compilation" "$T/inc.log" && [ "$("$T/i4/p")" = 4 ] && [ ! -e "$held.lock" ] ||
  fail "a dead compile's lock kept the folder: $(cat "$T/inc.log")"
CRA_HARNESS_INCREMENTAL=0 prog "$T/i5" 5
! grep -q "Incremental compilation" "$T/inc.log" && [ "$("$T/i5/p")" = 5 ] || fail "CRA_HARNESS_INCREMENTAL=0 still compiled incrementally"
# A compile that fails says so and leaves no binary.
mkdir -p "$T/i6"; echo 'func a() -> Int { "no" }' > "$T/i6/a.swift"; echo 'func b() -> Int { 0 }' > "$T/i6/b.swift"
echo 'print(a() + b())' > "$T/i6/main.swift"
! "$SHIM" swiftc "$T/i6/main.swift" "$T/i6/a.swift" "$T/i6/b.swift" -o "$T/i6/p" > /dev/null 2>&1 && [ ! -e "$T/i6/p" ] ||
  fail "a failing incremental compile passed or left a binary"
# Switched off: compiles, stores nothing.
before="$(find "$T/cache" -type f | wc -l)"
CRA_HARNESS_CACHE=0 "$SHIM" swiftc "$T/src/s.swift" -o "$T/c/s"
[ "$(find "$T/cache" -type f | wc -l)" = "$before" ] && [ "$("$T/c/s")" = "swift 1" ] || fail "CRA_HARNESS_CACHE=0 still used the cache"
# Every other xcrun call is xcrun's.
[ "$("$SHIM" --sdk macosx --show-sdk-version)" = "$(/usr/bin/xcrun --sdk macosx --show-sdk-version)" ] ||
  fail "xcrun --show-sdk-version didn't pass through"
echo "harness cache: hits on the same compile, a module's too, and on a library whose module is unchanged; CraCore builds incrementally, and so do the misses; misses on a changed source, header or flag, skips temporary rpaths and swiftc -c"
