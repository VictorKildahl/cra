#!/bin/bash
# scripts/scenario-helper.sh: a scenario's helper (click, cover, compare-png...) compiles once per source and command
# into build/scenario-helpers and is cloned into the scenario's folder, which scenario.sh empties on every run.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "scenario helper: $*" >&2; exit 1; }
ROOT="$T/root"
mkdir -p "$ROOT/src" "$T/bin"
# A compiler that counts its runs and writes a program printing its source's first line.
cat > "$T/bin/cc" <<'CC'
#!/bin/bash
echo run >> "$CC_COUNT"
src="" out=""
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; *) src="$1"; shift ;; esac; done
printf '#!/bin/bash\necho "%s"\n' "$(head -1 "$src")" > "$out"
chmod +x "$out"
CC
chmod +x "$T/bin/cc"
export CC_COUNT="$T/count"
echo one > "$ROOT/src/h.c"
source scripts/scenario-helper.sh
runs() { wc -l < "$CC_COUNT" | tr -d ' '; }
OUT="$T/out1"; mkdir -p "$OUT"
helper h h-build.log "$ROOT/src/h.c" "$T/bin/cc" -O || fail "the first build failed: $(cat "$OUT/h-build.log")"
[ "$("$OUT/h")" = one ] && [ "$(runs)" = 1 ] || fail "the first build didn't give a working helper"
OUT="$T/out2"; mkdir -p "$OUT"
helper h h-build.log "$ROOT/src/h.c" "$T/bin/cc" -O
[ "$("$OUT/h")" = one ] && [ "$(runs)" = 1 ] || fail "another scenario's folder compiled the same helper again ($(runs) runs)"
echo two > "$ROOT/src/h.c"
OUT="$T/out3"; mkdir -p "$OUT"
helper h h-build.log "$ROOT/src/h.c" "$T/bin/cc" -O
[ "$("$OUT/h")" = two ] && [ "$(runs)" = 2 ] || fail "a changed source didn't compile again"
OUT="$T/out4"; mkdir -p "$OUT"
helper h h-build.log "$ROOT/src/h.c" "$T/bin/cc" -O -g
[ "$(runs)" = 3 ] || fail "another compile command used the same helper"
printf '#!/bin/bash\necho broken >&2; exit 1\n' > "$T/bin/bad"; chmod +x "$T/bin/bad"
OUT="$T/out5"; mkdir -p "$OUT"
! helper h h-build.log "$ROOT/src/h.c" "$T/bin/bad" || fail "a failed compile gave a helper"
[ ! -e "$OUT/h" ] && grep -q broken "$OUT/h-build.log" || fail "a failed compile left no log or left a helper"
[ -z "$(ls -A "$ROOT/build/scenario-helpers" | grep '^\.')" ] || fail "a failed compile left a temporary file"
echo "scenario helper: compiles once per source and command, clones into each scenario's folder, fails cleanly"
