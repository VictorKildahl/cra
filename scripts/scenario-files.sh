#!/bin/bash
# Run each scenario containing a snapshot. Keep the first output when a retry is needed.
run_snapshots() {
  local directory="$1" output="$2" runner="$3" file name
  while IFS= read -r -d '' file; do
    name=${file##*/}
    name=${name%.scenario}
    if "$runner" "$name" </dev/null > "$output/$name.out" 2>&1; then
      passed+=("$name")
    else
      cp "$output/$name.out" "$output/$name.first.out"
      if "$runner" "$name" </dev/null > "$output/$name.out" 2>&1; then
        passed+=("$name"); flaky+=("$name")
      else
        failed+=("$name")
      fi
    fi
  done < <(grep --null -l '^snapshot ' "$directory"/*.scenario)
}

# Keep reports written since this run started for its processes and their children.
collect_crash_reports() {
  local directory="$1" started="$2" output="$3" file pid
  shift 3
  while IFS= read -r -d '' file; do
    for pid in "$@"; do
      if grep -Eq "\"(pid|parentPid)\" *: *${pid}[^0-9]" "$file"; then
        problem "crash report ${file##*/}"
        cp "$file" "$output/"
        break
      fi
    done
  done < <(find "$directory" -name '*.ips' -newer "$started" -print0 2>/dev/null)
}
