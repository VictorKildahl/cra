#!/bin/bash
# scripts/macho-files.sh on a made-up bundle: a universal binary and a thin one are listed once each, by their own
# paths (spaces and "(GPU)" too), and a text file isn't. `file` pads its description, which an anchored Mach-O* match
# missed, so the notarization check in scripts/build.sh checked no binary; and a universal binary's
# "(for architecture …)" lines name no file.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "Mach-O files: $*" >&2; exit 1; }
echo 'int main(void) { return 0; }' > "$T/main.c"
mkdir -p "$T/App/Helper (GPU).app"
cc -arch arm64 -arch x86_64 "$T/main.c" -o "$T/App/Helper (GPU).app/Universal Tool"
cc "$T/main.c" -o "$T/App/thin"
echo 'Mach-O in its text, not its kind' > "$T/App/notes.txt"

listed="$(scripts/macho-files.sh "$T/App" | tr '\0' '\n' | sed "s#^$T/App/##" | sort)"
want="$(printf '%s\n' "Helper (GPU).app/Universal Tool" thin)"
[ "$listed" = "$want" ] || fail "listed $(printf '[%s] ' "$listed"), not the two binaries"
[ -z "$(scripts/macho-files.sh "$T/App" -name '*.txt' | tr -d '\0')" ] || fail "the find tests weren't applied"
echo "Mach-O files: a universal and a thin binary listed once each by path, a text file not"
