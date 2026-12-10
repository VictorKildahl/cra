# Sourced by scripts/scenario.sh all. When the Mac stops starting apps, the rest of the shard is not run.
# On 10 Dec 2026 one Cra hung on GitHub's virtual Mac and every Cra after it stayed at 22 MB without a line of log:
# 17 scenarios each took their full timeouts, as failures with nothing to do with them, until the job's 75 minutes ran
# out. After WEDGE_AFTER Cras in a row that don't start, those left say why they didn't run instead.
WEDGE_AFTER="${WEDGE_AFTER:-4}"

# wedge_note <dir> <a scenario's output>: counts the Cras in a row that didn't start, and marks the Mac wedged at
# WEDGE_AFTER. Lanes call it as each scenario ends, so "in a row" is in the order they end.
wedge_note() {
  local dir="$1" out="$2" n
  until mkdir "$dir/wedge.lock" 2>/dev/null; do sleep 0.05; done
  n=$(cat "$dir/no-start" 2>/dev/null || echo 0)
  if grep -q "Cra did not start reading commands" "$out" 2>/dev/null; then
    n=$((n + 1))
  elif grep -qE "^[a-z0-9-]+: skipped" "$out" 2>/dev/null; then
    : # Started no Cra: says nothing either way.
  else
    n=0
  fi
  echo "$n" > "$dir/no-start"
  [ "$n" -ge "$WEDGE_AFTER" ] && [ ! -e "$dir/wedged" ] &&
    echo "not run: the $n Cras before it didn't start, so the Mac stopped starting apps (see their sample-start.txt)" > "$dir/wedged"
  rmdir "$dir/wedge.lock"
}

# wedge_reason <dir>: why scenarios no longer run, or nothing (and status 1) while they still do.
wedge_reason() { cat "$1/wedged" 2>/dev/null; }
