#!/bin/bash
# scripts/until-log.sh: polls a readout until its line comes, without a Cra: `send` here logs what the app would.
set -u
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=until-log.sh
source scripts/until-log.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
log="$work/cra.log" sent=0 after=1 fails=0
logs="$log"$'\n'"$work/never-written.log"
send() { sent=$((sent + 1)); if [ "$sent" -ge "$after" ]; then echo "window state a: ready" >> "$log"; else echo "window state a: busy" >> "$log"; fi; }
check() { if [ "$2" != "$3" ]; then echo "✗ $1: [$2], expected [$3]"; fails=$((fails + 1)); fi; }

echo "window state a: busy" > "$log"
out=$(until_log 'window state a: ready' 5 "$logs" cra://debug?windowState=a); check "a state that is there passes" $? 0
check "and says it took a tenth of a second" "$out" "  until-log: about 0.1 s for window state a: ready"

sent=0 after=3
until_log 'window state a: ready' 5 "$logs" cra://debug?windowState=a > "$work/out"; check "a state that comes later passes" $? 0
check "it asked every half second" "$sent" 3
check "and says how long it took" "$(cat "$work/out")" "  until-log: about 1.1 s for window state a: ready"

# "ready" is in the log from the runs above: it must not answer for this one.
sent=0 after=99
until_log 'window state a: ready' 1 "$logs" cra://debug?windowState=a > "$work/out"; check "an earlier line doesn't count" $? 1
check "it stops at its limit" "$sent" 2
[ "$fails" = 0 ] || exit 1
echo "until-log: polls, times and gives up as it should."
