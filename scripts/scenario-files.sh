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
        cp "$file" "$output/"
        # A fault macOS logged in its own code (os_log_fault: a simulated report, the process went on) is kept and named,
        # not a crash: macOS 27's IconServices wrote one each time Chromium set a web app's icon (13 Nightly failures,
        # 7 Dec 2026). Cra's own faults still count.
        if head -1 "$file" | grep -q '"is_simulated" *: *1' && grep -Eq '"subsystem" *: *"com\.apple\.' "$file"; then
          echo "  note: macOS logged a fault in its own code, not a crash: ${file##*/}"
        else
          problem "crash report ${file##*/}"
        fi
        break
      fi
    done
  done < <(find "$directory" -name '*.ips' -newer "$started" -print0 2>/dev/null)
}

# A scenario that can't pass on GitHub's virtual Mac says why ("requires real-mac <why>"): on it (CRA_SCENARIO_VM=1, the
# Nightly) this prints the why and the scenario is skipped; on a Mac it runs. Victor, 7 Dec 2026: no reason to run what
# never passes there.
real_mac_reason() {
  [ "${CRA_SCENARIO_VM:-}" = "1" ] || return 1
  sed -n 's/^requires real-mac  *//p' "$1" | head -1 | grep .
}

# "requires layer-backdrop <why>": what it reads exists only on the CABackdropLayer path, so a run with
# CRA_FLAGS=backdrop=material (the Nightly's other half) skips it and prints the reason; any other run takes it.
layer_backdrop_reason() {
  [[ "&${CRA_FLAGS:-}&" == *"&backdrop=material&"* ]] || return 1
  sed -n 's/^requires layer-backdrop  *//p' "$1" | head -1 | grep .
}

# "requires macos <major> <why>": what it checks only that macOS and later do (#1318: ⌘N's bar takes keys during the
# slide into full screen only on macOS 27, where Cra draws that slide itself). On an older macOS this prints the why and
# the scenario is skipped. CRA_SCENARIO_MACOS stands in for this Mac's major version (tests).
older_macos_reason() {
  local needed why have
  needed=$(sed -n 's/^requires macos  *\([0-9][0-9]*\).*/\1/p' "$1" | head -1)
  [ -n "$needed" ] || return 1
  have=${CRA_SCENARIO_MACOS:-$(sw_vers -productVersion | cut -d. -f1)}
  [ "$have" -lt "$needed" ] || return 1
  why=$(sed -n 's/^requires macos  *[0-9][0-9]*  *//p' "$1" | head -1)
  echo "needs macOS $needed${why:+: $why}"
}

# Whether `scenario.sh all` may run it beside others (CRA_LANES): not one that takes the screen, serves a fixed port or
# compares snapshots, nor one that "requires alone <why>": what it measures (frames, helpers reaped, a core's worth of
# CPU, focus) goes wrong while two other Cras share GitHub's virtual Mac, though it passes there by itself.
runs_in_lane() {
  ! grep -qE '^(requires screen|requires alone |port |snapshot)' "$1"
}
