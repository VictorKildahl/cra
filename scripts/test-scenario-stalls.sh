#!/bin/bash
# scripts/scenario-stalls.sh: which stalls a scenario's budget counts.
set -u
cd "$(dirname "$0")/.."
source scripts/scenario-stalls.sh
fails=0 checks=0
counts() { # <expected "start-up longest over50 over16"> <what> <hitch lines…>
  checks=$((checks + 1))
  local want="$1" what="$2" got; shift 2
  got="$(printf '%s\n' "$@" | scenario_stalls)"
  [ "$got" = "$want" ] || { echo "✗ $what: got [$got], expected [$want]"; fails=$((fails + 1)); }
}
counts "300 80 1 2" "start-up is before the first command; after it, stalls count" \
  "1.0 stall 300.0" "2.0 mark cra://action/newEasel" "2.1 stall 80.0" "2.2 stall 20.0" "2.3 stall 10.0"
counts "120 0 0 0" "Cra's own marks before the first command are still start-up" \
  "1.0 mark page-shown" "1.1 stall 120.0" "1.2 mark load-end" "1.3 stall 60.0"
# A relaunched Cra restores its tabs (page-shown, load-end) before the next command: start-up, not the budget's (easel).
counts "204 90 1 1" "a relaunch starts over until the next command" \
  "1.0 mark cra://action/newEasel" "1.1 stall 90.0" "0 relaunch" "5.0 mark page-shown" "5.1 stall 204.5" \
  "5.2 mark load-end" "5.3 stall 71.0" "6.0 mark cra://debug?browserWindows=relaunched" "6.1 stall 13.8"
counts "0 30 0 1" "a snapshot's own drawing isn't counted, the next mark's stalls are" \
  "1.0 mark cra://debug?snapshot=row" "1.1 stall 400.0" "2.0 mark page-shown" "2.1 stall 30.0"
counts "0 0 0 0" "no stalls" "1.0 mark cra://action/newTab"
[ "$fails" -eq 0 ] && echo "Scenario stalls: $checks checks passed" || { echo "Scenario stalls: $fails of $checks failed"; exit 1; }
