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
# scripts/stall-agreement.py: the recorder's stalls and HitchMonitor's, laid over each other. The log's clock reads 10 at
# 08:00:00, when the recorder's session starts, so the recorder's `at` 5 is 15 in the log.
dir="$(mktemp -d)"; trap 'rm -rf "$dir"' EXIT
agree() { # <expected "recorder hitch disagree"> <what> <recorder's "at ms" pairs, comma-separated> <hitch lines…>
  checks=$((checks + 1))
  local want="$1" what="$2" got; python3 -I - "$3" > "$dir/report.json" <<'PY'
import json, sys
stalls = [dict(zip(("at", "ms"), map(float, p.split()))) for p in sys.argv[1].split(",") if p.strip()]
print(json.dumps({"session": {"startedAt": "2026-12-23T08:00:00Z"},
                  "mainThread": {"freezes": len(stalls), "outsideFreezes": 0, "recent": stalls[-40:]}}))
PY
  shift 3; printf '%s\n' "10.000 clock 1798012800.000" "10.100 stall 9.0" "$@" > "$dir/hitch.log"
  got="$(python3 -I scripts/stall-agreement.py "$dir/report.json" "$dir/hitch.log")"
  [ "$got" = "$want" ] || { echo "✗ $what: got [$got], expected [$want]"; fails=$((fails + 1)); }
}
# remote-debugging-asks on a busy Mac: 7 to 4, and the same time all along.
agree "4 1 0" "a pass of several shorter stalls is one stall to the recorder" "5 450,8 300,9 320,12 400" \
  "14.700 stall 148.0" "14.852 stall 147.0" "15.000 stall 144.0" "17.850 stall 145.0" "18.000 stall 146.0" \
  "18.840 stall 155.0" "19.000 stall 155.0" "22.000 stall 396.0"
agree "0 3 1" "stalls the recorder missed" "" "15.0 stall 300.0" "16.0 stall 300.0" "17.0 stall 300.0"
agree "3 0 1" "stalls the recorder made up" "5 300,6 300,7 300" "30.0 stall 9.0"
agree "3 3 1" "as many, at other times" "5 300,6 300,7 300" "25.0 stall 300.0" "26.0 stall 300.0" "27.0 stall 300.0"
agree "2 0 0" "two that don't match are let go" "5 300,6 300" "30.0 stall 9.0"
agree "0 0 0" "neither saw any" ""
[ "$fails" -eq 0 ] && echo "Scenario stalls: $checks checks passed" || { echo "Scenario stalls: $fails of $checks failed"; exit 1; }
