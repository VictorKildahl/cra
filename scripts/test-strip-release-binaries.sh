#!/bin/bash
# Tests scripts/strip-release-binaries.sh on compiled Mach-O executables and a dylib:
#   1. Extracts matching .dSYM bundles, verifies UUIDs and atos symbolication after removing .o files,
#      strips executables fully and strips the dylib with -x (keeping exported symbols).
#   2. Fails without stripping any binary when dsymutil fails, omits the DWARF payload, produces a wrong UUID, or finds no debug info.
#   3. build.sh strips every binary of ours it ships, and release.sh wants a dSYM for each.
set -euo pipefail
cd "$(dirname "$0")/.."

T="$(mktemp -d /tmp/cra-test-strip.XXXXXX)"
trap 'rm -rf "$T"' EXIT
fail() { echo "strip-release-binaries test: $*" >&2; exit 1; }
ARCH="$(uname -m)"

cat > "$T/cra.c" <<'C'
static int cra_private_helper(int x) { return x * 3 + 1; }
int main(void) { return cra_private_helper(0) - 1; }
C
cat > "$T/plugin_host.c" <<'C'
static int plugin_private_helper(int x) { return x + 2; }
int main(void) { return plugin_private_helper(0) - 2; }
C
cat > "$T/dock_tile.c" <<'C'
static int cra_dock_tile_local(int x) { return x + 5; }
__attribute__((visibility("default"))) int cra_dock_tile_export(int x) { return cra_dock_tile_local(x); }
C

build_fixtures() {
  local dir="$1"
  rm -rf "$dir"
  mkdir -p "$dir/obj" "$dir/bin"
  cc -g -O0 -arch "$ARCH" -c "$T/cra.c" -o "$dir/obj/cra.o"
  cc -g -O0 -arch "$ARCH" "$dir/obj/cra.o" -o "$dir/bin/Cra"
  cc -g -O0 -arch "$ARCH" -c "$T/plugin_host.c" -o "$dir/obj/plugin_host.o"
  cc -g -O0 -arch "$ARCH" "$dir/obj/plugin_host.o" -o "$dir/bin/CraPluginHost"
  cc -g -O0 -arch "$ARCH" -c "$T/dock_tile.c" -o "$dir/obj/dock_tile.o"
  cc -g -O0 -arch "$ARCH" -dynamiclib "$dir/obj/dock_tile.o" -o "$dir/bin/CraDockTile"
}

# 1. Happy path: extract dSYMs, strip, remove .o files, and prove UUID match + atos symbolication.
build_fixtures "$T/ok"
CRA_ADDR="$(nm "$T/ok/bin/Cra" | awk '/_cra_private_helper$/ { print "0x" $1; exit }')"
[ -n "$CRA_ADDR" ] || fail "missing cra_private_helper symbol before strip"

scripts/strip-release-binaries.sh "$T/ok/dSYMs" \
  --exec "$T/ok/bin/Cra" \
  --exec "$T/ok/bin/CraPluginHost" \
  --dylib "$T/ok/bin/CraDockTile"

rm -rf "$T/ok/obj"

for name in Cra CraPluginHost CraDockTile; do
  dwarf="$T/ok/dSYMs/$name.dSYM/Contents/Resources/DWARF/$name"
  [ -s "$dwarf" ] || fail "missing DWARF payload for $name"
  bin_uuid="$(dwarfdump --uuid "$T/ok/bin/$name" | awk '$1 == "UUID:" { print $2, $3 }')"
  dsym_uuid="$(dwarfdump --uuid "$dwarf" | awk '$1 == "UUID:" { print $2, $3 }')"
  [ -n "$bin_uuid" ] && [ "$bin_uuid" = "$dsym_uuid" ] || fail "UUID mismatch for $name ($bin_uuid vs $dsym_uuid)"
done

if nm "$T/ok/bin/Cra" 2>/dev/null | grep -q 'cra_private_helper'; then
  fail "Cra still has local symbols after strip"
fi
if nm "$T/ok/bin/CraPluginHost" 2>/dev/null | grep -q 'plugin_private_helper'; then
  fail "CraPluginHost still has local symbols after strip"
fi
if nm "$T/ok/bin/CraDockTile" 2>/dev/null | grep -q 'cra_dock_tile_local'; then
  fail "CraDockTile still has local symbols after strip -x"
fi
nm -gU "$T/ok/bin/CraDockTile" | grep -q '_cra_dock_tile_export' ||
  fail "CraDockTile lost exported symbol after strip -x"

SYM="$(atos -o "$T/ok/dSYMs/Cra.dSYM/Contents/Resources/DWARF/Cra" -arch "$ARCH" "$CRA_ADDR")"
grep -q 'cra_private_helper.*cra\.c:' <<<"$SYM" || fail "atos failed to symbolicate from dSYM: $SYM"

# 2. Failure on 3rd binary must fail the script and leave ALL 3 binaries untouched.
build_fixtures "$T/fail-exit"
cp -R "$T/fail-exit/bin" "$T/fail-exit/orig"
cat > "$T/fail-3rd-dsymutil" <<'STUB'
#!/bin/bash
set -euo pipefail
case "$(basename "$1")" in
  CraDockTile) echo "simulated dsymutil failure" >&2; exit 1 ;;
  *) exec dsymutil "$@" ;;
esac
STUB
chmod +x "$T/fail-3rd-dsymutil"
if CRA_DSYMUTIL="$T/fail-3rd-dsymutil" scripts/strip-release-binaries.sh "$T/fail-exit/dSYMs" \
  --exec "$T/fail-exit/bin/Cra" \
  --exec "$T/fail-exit/bin/CraPluginHost" \
  --dylib "$T/fail-exit/bin/CraDockTile" 2>/dev/null; then
  fail "dsymutil exit 1 did not fail strip-release-binaries.sh"
fi
for name in Cra CraPluginHost CraDockTile; do
  cmp -s "$T/fail-exit/orig/$name" "$T/fail-exit/bin/$name" || fail "$name was modified after dsymutil failure"
done

# 3. dsymutil exiting 0 without writing the DWARF payload must fail without stripping.
build_fixtures "$T/fail-missing"
cp -R "$T/fail-missing/bin" "$T/fail-missing/orig"
cat > "$T/noop-dsymutil" <<'STUB'
#!/bin/bash
mkdir -p "$3/Contents/Resources/DWARF"
exit 0
STUB
chmod +x "$T/noop-dsymutil"
if CRA_DSYMUTIL="$T/noop-dsymutil" scripts/strip-release-binaries.sh "$T/fail-missing/dSYMs" \
  --exec "$T/fail-missing/bin/Cra" \
  --exec "$T/fail-missing/bin/CraPluginHost" \
  --dylib "$T/fail-missing/bin/CraDockTile" 2>/dev/null; then
  fail "missing DWARF payload did not fail strip-release-binaries.sh"
fi
for name in Cra CraPluginHost CraDockTile; do
  cmp -s "$T/fail-missing/orig/$name" "$T/fail-missing/bin/$name" || fail "$name was modified when DWARF was missing"
done

# 4. dsymutil writing a mismatched UUID must fail without stripping.
build_fixtures "$T/fail-uuid"
cp -R "$T/fail-uuid/bin" "$T/fail-uuid/orig"
cat > "$T/wrong-uuid-dsymutil" <<STUB
#!/bin/bash
set -euo pipefail
name="\$(basename "\$1")"
mkdir -p "\$3/Contents/Resources/DWARF"
cp "$T/ok/dSYMs/Cra.dSYM/Contents/Resources/DWARF/Cra" "\$3/Contents/Resources/DWARF/\$name"
STUB
chmod +x "$T/wrong-uuid-dsymutil"
if CRA_DSYMUTIL="$T/wrong-uuid-dsymutil" scripts/strip-release-binaries.sh "$T/fail-uuid/dSYMs" \
  --exec "$T/fail-uuid/bin/Cra" \
  --exec "$T/fail-uuid/bin/CraPluginHost" \
  --dylib "$T/fail-uuid/bin/CraDockTile" 2>/dev/null; then
  fail "UUID mismatch did not fail strip-release-binaries.sh"
fi
for name in Cra CraPluginHost CraDockTile; do
  cmp -s "$T/fail-uuid/orig/$name" "$T/fail-uuid/bin/$name" || fail "$name was modified on UUID mismatch"
done

# 5. A dSYM with the right UUID and no debug info in it (the .o files were gone, or built without -g) names nothing.
build_fixtures "$T/fail-empty"
cp -R "$T/fail-empty/bin" "$T/fail-empty/orig"
rm -rf "$T/fail-empty/obj"
if scripts/strip-release-binaries.sh "$T/fail-empty/dSYMs" \
  --exec "$T/fail-empty/bin/Cra" \
  --exec "$T/fail-empty/bin/CraPluginHost" \
  --dylib "$T/fail-empty/bin/CraDockTile" 2>/dev/null; then
  fail "dSYMs without debug info did not fail strip-release-binaries.sh"
fi
for name in Cra CraPluginHost CraDockTile; do
  cmp -s "$T/fail-empty/orig/$name" "$T/fail-empty/bin/$name" || fail "$name was modified when its dSYM was empty"
done

# 3. Every binary of ours in the bundle (the ones build.sh checks the SDK of) is stripped, and a release wants its dSYM.
names_after() { sed -n "/^ *$1/,/[^\\\\]\$/p" "$2" | grep -oE 'MacOS/(\$EXE|Cra[A-Za-z]+)' | sed -e 's|MacOS/||' -e 's|\$EXE|Cra|' | sort -u; }
OURS="$(names_after 'scripts\/check-sdk-version.sh' scripts/build.sh)"
STRIPPED="$(names_after 'scripts\/strip-release-binaries.sh' scripts/build.sh)"
WANTED="$(sed -n 's/^ *for dsym_bin in \(.*\); do$/\1/p' scripts/release.sh | tr ' ' '\n' | sort -u)"
grep -qx CraDockTile <<< "$OURS" || fail "could not read build.sh's own binaries: $OURS"
[ "$OURS" = "$STRIPPED" ] || fail "build.sh ships" $OURS "but strips" $STRIPPED
[ "$OURS" = "$WANTED" ] || fail "build.sh ships" $OURS "but release.sh wants the dSYMs of" $WANTED

echo "Strip release binaries: dSYMs verified (UUID + atos), execs stripped, dylib exports kept, failures leave binaries untouched"
