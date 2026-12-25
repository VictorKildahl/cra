#!/bin/bash
# Incremental builds behind the harness cache: CraCore's library for the harnesses (scripts/harness-cracore.sh) and a
# harness compile that misses (scripts/harness-cache/xcrun, build/harness-inc). Apart from test-harness-cache.sh so the
# two run side by side.
set -euo pipefail
cd "$(dirname "$0")/.."
SHIM="$PWD/scripts/harness-cache/xcrun"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export CRA_HARNESS_CACHE_DIR="$T/cache" CRA_HARNESS_CACHE_LOG="$T/log" CRA_HARNESS_INC_DIR="$T/inc"
# A run with the cache off (CRA_HARNESS_CACHE=0 scripts/test.sh) still tests it.
unset CRA_HARNESS_CACHE
fail() { echo "harness incremental: $*" >&2; [ -f "$T/log" ] && sed 's/^/  log: /' "$T/log" >&2; exit 1; }
last() { tail -1 "$T/log" | cut -d' ' -f1; }
mkdir -p "$T/src"

# harness-cracore.sh builds CraCore incrementally, in a repo of its own here: after a change in one file, only that file
# compiles again, and a file whose date changed but not its bytes doesn't. While another build holds the folder, one
# waits for it and links what it made; only past CRA_CRACORE_WAIT seconds does it compile all of it, beside, leaving the
# folder alone. The driver says what it compiles (-driver-show-incremental: an unchanged object isn't written again, so
# its date tells nothing).
R="$T/repo"; C="$R/Packages/CraCore/Sources/CraCore"
mkdir -p "$R/scripts" "$C/Perf" "$C/Mobile" "$C/Design"
cp scripts/harness-cracore.sh "$R/scripts/"
echo 'public func one() -> Int { 1 }' > "$C/One.swift"
echo 'public func two() -> Int { 2 }' > "$C/Two.swift"
echo 'public func perf() -> Int { 3 }' > "$C/Perf/Perf.swift"
echo 'public func design() -> Int { 4 }' > "$C/Design/Design.swift"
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
# The serial lane's first suite started beside the library's own build, found the folder held and compiled all of
# CraCore on one core: 473 s on CI (8 Dec 2026). Now it waits for the build and compiles nothing. Here the "build" is a
# process that holds the folder for 2 s, then puts the library in place.
echo 'public func one() -> Int { 12 }' > "$C/One.swift"
cracore
made="$(built | grep -vx "$before")"
mv "$R/build/harness-cracore/$made" "$T/made"
mkdir "$inc.lock"
( sleep 2; mv "$T/made" "$R/build/harness-cracore/$made"; rm -rf "$inc.lock" ) &
echo $! > "$inc.lock/pid"
start=$SECONDS
cracore
wait
! grep -q "Building CraCore" "$T/cracore.log" || fail "a build compiled CraCore while another was building it: $(cat "$T/cracore.log")"
[ $((SECONDS - start)) -ge 1 ] || fail "a build didn't wait for the one holding the folder"
cmp -s "$R/build/harness-cracore/$made/libCraCore.dylib" "$(ls -d "$R"/build/harness-cracore/live-*)/libCraCore.dylib" ||
  fail "a build that waited didn't link the library the other one made"
# One that holds the folder past CRA_CRACORE_WAIT (a build that hangs) doesn't hold the harness up: it compiles beside.
before="$(built)"
mkdir "$inc.lock"; echo $$ > "$inc.lock/pid"
echo 'public func one() -> Int { 11 }' > "$C/One.swift"
CRA_CRACORE_WAIT=1 cracore
! grep -q "Incremental compilation" "$T/cracore.log" || fail "a build used the incremental folder while another held it"
[ "$(built)" != "$before" ] && [ -s "$R/build/harness-cracore/$(built)/libCraCore.dylib" ] || fail "the build beside made no library"
rm -rf "$inc.lock"
# Two harnesses that keep the library for coverage.py at once: each copies it under a name of its own and renames it, so
# neither writes to the file the other is putting there. This cp fails on the shared name, as CI's did under the other's.
mkdir -p "$T/keep" "$T/cp"
printf '%s\n' '#!/bin/bash' 'to="${!#}"' "case \"\$to\" in \"$T/keep/\"|\"$T/keep\"|\"$T/keep/libCraCore.dylib\") echo \"cp: \$to: No such file or directory\" >&2; exit 1 ;; esac" \
  'exec /bin/cp "$@"' > "$T/cp/cp"
chmod +x "$T/cp/cp"
CRA_TEST_KEEP="$T/keep" PATH="$T/cp:$PATH" cracore
[ "$(ls -A "$T/keep")" = libCraCore.dylib ] || fail "the kept library isn't there alone: $(ls -A "$T/keep")"
cmp -s "$T/keep/libCraCore.dylib" "$(ls -d "$R"/build/harness-cracore/live-*)/libCraCore.dylib" || fail "the kept library isn't the one harnesses link"
# Another SDK path must not reuse a module built against the old one, even with the same compiler and sources.
before="$(built)"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)/" cracore
grep -q "Building CraCore" "$T/cracore.log" && [ "$(built)" != "$before" ] ||
  fail "another SDK reused CraCore's cached module"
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
echo "harness incremental: CraCore's library and the misses build incrementally: only a changed file compiles, by its bytes; a held folder is waited for, and past the wait built beside whole"
