#!/bin/bash
# scripts/scenario-wedge.sh: after WEDGE_AFTER scenarios in a row whose Cra didn't start, scenario.sh all runs no more.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "scenario wedge: $*" >&2; exit 1; }
source scripts/scenario-wedge.sh
echo "  ✗ Cra did not start reading commands in 30 s" > "$T/stuck.out"
echo "  ✗ no log line matching: something" > "$T/other.out"
echo "x: passed" > "$T/fine.out"
echo "y: skipped on the virtual Mac (needs the display's every frame)" > "$T/skipped.out"

[ "$WEDGE_AFTER" = 4 ] || fail "the default is $WEDGE_AFTER Cras in a row, not 4"
wedge_reason "$T" && fail "a fresh run counts as wedged"
for _ in 1 2 3; do wedge_note "$T" "$T/stuck.out"; done
wedge_reason "$T" > /dev/null && fail "three Cras that didn't start already stopped the run"
# Another failure, or a pass, between them starts the count again: only a Mac that starts nothing stops the run.
wedge_note "$T" "$T/other.out"
for _ in 1 2 3; do wedge_note "$T" "$T/stuck.out"; done
wedge_reason "$T" > /dev/null && fail "a failure of another kind didn't start the count again"
wedge_note "$T" "$T/fine.out"
# A scenario skipped on this Mac started no Cra: it neither counts nor starts the count again.
for _ in 1 2; do wedge_note "$T" "$T/stuck.out"; done
wedge_note "$T" "$T/skipped.out"
for _ in 1 2; do wedge_note "$T" "$T/stuck.out"; done
reason="$(wedge_reason "$T")" || fail "four Cras in a row that didn't start didn't stop the run"
[[ "$reason" == "not run: the 4 Cras before it didn't start"* ]] || fail "the reason reads: $reason"
# The first reason stays: later notes don't change what the rest of the shard prints.
wedge_note "$T" "$T/stuck.out"
[ "$(wedge_reason "$T")" = "$reason" ] || fail "a later note changed the reason"
[ ! -e "$T/wedge.lock" ] || fail "the lock was left behind"

# Lanes note at once: every note counts, none is lost to another's write.
U="$T/lanes"; mkdir "$U"
WEDGE_AFTER=1000
for _ in $(seq 1 12); do wedge_note "$U" "$T/stuck.out" & done
wait
[ "$(cat "$U/no-start")" = 12 ] || fail "12 notes at once counted $(cat "$U/no-start")"
echo "scenario wedge: stops after 4 Cras in a row that don't start, skips leave the count, any other result counts again, safe across lanes"
