#!/bin/bash
# until_log <regex> <seconds> <logs, one per line> <cra://…>…: scenario.sh's until-log. Sends the commands (with the caller's
# `send`) every half second until a line logged from here on matches, and looks for it several times in between, so a
# state that is there at once costs a tenth of a second and not a half. Says how long it took: a state that comes late
# still passes, and the time shows it (Discussion #1641). Fails after <seconds>. Tested by scripts/test-until-log.sh.
until_log() {
  local re="$1" limit="$2" logs="$3" files=() sizes=() f k size nap c waited=0
  shift 3
  # Only what is logged from here on: an earlier readout with the same label must not answer for this one.
  while IFS= read -r f; do files+=("$f"); sizes+=("$(stat -f %z "$f" 2>/dev/null || echo 0)"); done <<< "$logs"
  while [ "$waited" -lt $((limit * 10)) ]; do
    for c in "$@"; do send "$c"; done
    for nap in 1 1 1 2; do
      sleep "0.$nap"; waited=$((waited + nap))
      for k in "${!files[@]}"; do
        size=$(stat -f %z "${files[k]}" 2>/dev/null || echo 0)
        [ "$size" -gt "${sizes[k]}" ] || continue
        # Not grep -q: it ends at the first match, and under pipefail tail's broken pipe would then read as no match.
        if [ -n "$(tail -c +$((sizes[k] + 1)) "${files[k]}" 2>/dev/null | grep -Em1 -- "$re")" ]; then
          echo "  until-log: about $((waited / 10)).$((waited % 10)) s for $re"
          return 0
        fi
      done
    done
  done
  return 1
}
