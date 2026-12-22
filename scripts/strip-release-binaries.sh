#!/bin/bash
# Extracts .dSYM bundles and strips release Mach-O binaries before load-path checks and signing.
# Fails without modifying any binary if dsymutil fails, a DWARF payload is missing, UUIDs differ or
# a dSYM holds no debug info.
#   scripts/strip-release-binaries.sh <dsym-dir> [--exec <bin>]... [--dylib <bin>]...
set -euo pipefail

usage() {
  echo "usage: scripts/strip-release-binaries.sh <dsym-dir> [--exec <bin>]... [--dylib <bin>]..." >&2
  exit 2
}

[ $# -ge 3 ] || usage
DSYM_DIR="$1"
shift

DSYMUTIL="${CRA_DSYMUTIL:-dsymutil}"
STRIP="${CRA_STRIP:-strip}"
DWARFDUMP="${CRA_DWARFDUMP:-dwarfdump}"

EXECS=()
DYLIBS=()
ALL=()
while [ $# -gt 0 ]; do
  case "$1" in
    --exec)
      [ $# -ge 2 ] || usage
      EXECS+=("$2")
      ALL+=("$2")
      shift 2
      ;;
    --dylib)
      [ $# -ge 2 ] || usage
      DYLIBS+=("$2")
      ALL+=("$2")
      shift 2
      ;;
    *)
      usage
      ;;
  esac
done
[ "${#ALL[@]}" -gt 0 ] || usage

uuids_of() {
  "$DWARFDUMP" --uuid "$1" | awk '$1 == "UUID:" { print $2, $3 }' | sort
}

rm -rf "$DSYM_DIR"
mkdir -p "$DSYM_DIR"

# Extract and verify every dSYM before stripping any binary.
for bin in "${ALL[@]}"; do
  [ -s "$bin" ] || { echo "strip-release-binaries: missing binary: $bin" >&2; exit 1; }
  name="$(basename "$bin")"
  dsym="$DSYM_DIR/$name.dSYM"
  dwarf="$dsym/Contents/Resources/DWARF/$name"
  "$DSYMUTIL" "$bin" -o "$dsym"
  [ -s "$dwarf" ] || { echo "strip-release-binaries: missing DWARF payload: $dwarf" >&2; exit 1; }
  bin_uuid="$(uuids_of "$bin")"
  dsym_uuid="$(uuids_of "$dwarf")"
  if [ -z "$bin_uuid" ] || [ "$bin_uuid" != "$dsym_uuid" ]; then
    echo "strip-release-binaries: UUID mismatch for $name (binary: ${bin_uuid:-none}, dSYM: ${dsym_uuid:-none})" >&2
    exit 1
  fi
  # dsymutil only warns when the object files are gone, and the UUID still matches: such a dSYM names no address.
  units="$("$DWARFDUMP" --debug-info --recurse-depth=0 "$dwarf" | grep -c DW_TAG_compile_unit || true)"
  [ "${units:-0}" -gt 0 ] || { echo "strip-release-binaries: no debug info in $dsym" >&2; exit 1; }
done

for bin in "${EXECS[@]+"${EXECS[@]}"}"; do
  "$STRIP" "$bin"
done
# Keep exported symbols on dynamically loaded bundles (Dock tile plug-in).
for bin in "${DYLIBS[@]+"${DYLIBS[@]}"}"; do
  "$STRIP" -x "$bin"
done
