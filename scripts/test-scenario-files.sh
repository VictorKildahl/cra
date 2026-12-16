#!/bin/bash
# Exercise the same filename traversal the scenario runner uses, without a display or a live crash.
set -eu
cd "$(dirname "$0")/.." || exit 1
# shellcheck source=scenario-files.sh
source scripts/scenario-files.sh

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/scenarios" "$work/reports" "$work/out"
name=$'two words\n'
printf 'snapshot row sample\n' > "$work/scenarios/$name.scenario"
printf 'pace 1\n' > "$work/scenarios/ordinary.scenario"
passed=() failed=() flaky=()
run_snapshots "$work/scenarios" "$work/out" /bin/echo
if [[ ${#passed[@]} != 1 || ${passed[0]} != "$name" || ${#failed[@]} != 0 || ${#flaky[@]} != 0 ]]; then
  echo 'Expected one snapshot with its exact scenario name' >&2; exit 1
fi
cmp <(printf '%s\n' "$name") "$work/out/$name.out"

touch -t 200001010000 "$work/start"
parent_report=$'Cra Helper\nreport.ips'
main_report='Cra Main.ips'
printf '{"parentPid": 321}\n' > "$work/reports/$parent_report"
printf '{"pid": 654}\n' > "$work/reports/$main_report"
printf '{"pid": 3210}\n' > "$work/reports/unrelated.ips"
cp "$work/reports/$main_report" "$work/reports/old.ips"
touch -t 199901010000 "$work/reports/old.ips"
problems=()
problem() { problems+=("$1"); }
collect_crash_reports "$work/reports" "$work/start" "$work/out" 321 654
if [[ ${#problems[@]} != 2 || -e "$work/out/unrelated.ips" || -e "$work/out/old.ips" ]]; then
  echo 'Expected only reports for this run and its processes' >&2; exit 1
fi
for report in "$main_report" "$parent_report"; do
  cmp "$work/reports/$report" "$work/out/$report"
done

# A fault macOS logs in its own code (an os_log_fault, "is_simulated":1) is kept and named, but it is no crash: macOS 27's
# IconServices wrote one whenever Chromium set a web app's icon, and 13 Nightly scenarios failed on it (7 Dec 2026).
# One from Cra's own subsystem still is a problem.
rm -rf "$work/reports" "$work/out"; mkdir "$work/reports" "$work/out"
printf '{"is_simulated":1,"bug_type":"309"}\n{\n  "pid" : 777,\n  "os_fault" : {\n    "subsystem" : "com.apple.iconservices",\n    "format" : "%%@"\n  }\n}\n' > "$work/reports/ExcUserFault_Cra-apple.ips"
printf '{"is_simulated":1,"bug_type":"309"}\n{\n  "pid" : 777,\n  "os_fault" : {\n    "subsystem" : "dk.kildahl.cra",\n    "format" : "%%@"\n  }\n}\n' > "$work/reports/ExcUserFault_Cra-own.ips"
printf '{"bug_type":"309"}\n{\n  "pid" : 777,\n  "exception" : {"type" : "EXC_BAD_ACCESS"}\n}\n' > "$work/reports/Cra-crash.ips"
problems=()
notes=$(collect_crash_reports "$work/reports" "$work/start" "$work/out" 777)
collect_crash_reports "$work/reports" "$work/start" "$work/out" 777 > /dev/null
if [[ ${#problems[@]} != 2 || "${problems[*]}" == *apple* ]]; then
  echo "Expected the crash and Cra's own fault as problems, macOS's fault not: ${problems[*]}" >&2; exit 1
fi
[[ "$notes" == *"ExcUserFault_Cra-apple.ips"* ]] || { echo "Expected macOS's fault named in the output: $notes" >&2; exit 1; }
for report in ExcUserFault_Cra-apple.ips ExcUserFault_Cra-own.ips Cra-crash.ips; do
  cmp "$work/reports/$report" "$work/out/$report"
done
# "requires real-mac <why>": skipped on GitHub's virtual Mac (CRA_SCENARIO_VM=1, the Nightly), run everywhere else.
printf 'requires real-mac counts animation frames, which the virtual GPU drops\ncra://open\n' > "$work/vm.scenario"
printf 'requires screen\ncra://open\n' > "$work/screen.scenario"
why=$(CRA_SCENARIO_VM=1 real_mac_reason "$work/vm.scenario") || { echo 'Expected a reason on the virtual Mac' >&2; exit 1; }
[ "$why" = "counts animation frames, which the virtual GPU drops" ] || { echo "Wrong reason: $why" >&2; exit 1; }
! real_mac_reason "$work/vm.scenario" > /dev/null || { echo 'Expected it to run off the virtual Mac' >&2; exit 1; }
! CRA_SCENARIO_VM=1 real_mac_reason "$work/screen.scenario" > /dev/null || { echo 'Expected other scenarios to run on the virtual Mac' >&2; exit 1; }
# "requires layer-backdrop <why>": skipped on the NSVisualEffectView path (CRA_FLAGS=backdrop=material), run on the layer one.
printf 'requires layer-backdrop reads the glass capture\ncra://open\n' > "$work/layer.scenario"
why=$(CRA_FLAGS='backdrop=material' layer_backdrop_reason "$work/layer.scenario") || { echo 'Expected a reason on the material backdrop' >&2; exit 1; }
[ "$why" = "reads the glass capture" ] || { echo "Wrong reason: $why" >&2; exit 1; }
why=$(CRA_FLAGS='x=1&backdrop=material' layer_backdrop_reason "$work/layer.scenario") || { echo 'Expected the flag found among others' >&2; exit 1; }
! CRA_FLAGS='backdrop=layer' layer_backdrop_reason "$work/layer.scenario" > /dev/null || { echo 'Expected it to run on the layer backdrop' >&2; exit 1; }
! CRA_FLAGS= layer_backdrop_reason "$work/layer.scenario" > /dev/null || { echo 'Expected it to run with no flags' >&2; exit 1; }
! CRA_FLAGS='backdrop=material' layer_backdrop_reason "$work/screen.scenario" > /dev/null || { echo 'Expected other scenarios to run on the material backdrop' >&2; exit 1; }
# "requires macos <major> <why>": skipped on an older macOS, run on that one and later (#1318: what only macOS 27 does).
printf 'requires macos 27 types while the new window slides in, which only macOS 27 lets the bar take\ncra://open\n' > "$work/macos.scenario"
why=$(CRA_SCENARIO_MACOS=26 older_macos_reason "$work/macos.scenario") || { echo 'Expected a reason on macOS 26' >&2; exit 1; }
[ "$why" = "needs macOS 27: types while the new window slides in, which only macOS 27 lets the bar take" ] || { echo "Wrong reason: $why" >&2; exit 1; }
! CRA_SCENARIO_MACOS=27 older_macos_reason "$work/macos.scenario" > /dev/null || { echo 'Expected it to run on macOS 27' >&2; exit 1; }
! CRA_SCENARIO_MACOS=28 older_macos_reason "$work/macos.scenario" > /dev/null || { echo 'Expected it to run on macOS 28' >&2; exit 1; }
! CRA_SCENARIO_MACOS=26 older_macos_reason "$work/screen.scenario" > /dev/null || { echo 'Expected other scenarios to run on macOS 26' >&2; exit 1; }
older_macos_reason "$work/screen.scenario" > /dev/null && { echo 'Expected this Mac to run scenarios without the line' >&2; exit 1; }
# Lanes (scenario.sh all, CRA_LANES): what may run beside other scenarios.
printf 'cra://open\n' > "$work/plain.scenario"
printf 'requires alone counts helpers reaped, slower beside two other Cras\ncra://open\n' > "$work/alone.scenario"
printf 'port 8123\ncra://open\n' > "$work/port.scenario"
printf 'cra://open\nsnapshot SidebarView row\n' > "$work/snap.scenario"
runs_in_lane "$work/plain.scenario" || { echo 'Expected a plain scenario in a lane' >&2; exit 1; }
runs_in_lane "$work/vm.scenario" || { echo 'Expected a real-mac scenario in a lane where it runs' >&2; exit 1; }
for f in alone screen port snap; do
  ! runs_in_lane "$work/$f.scenario" || { echo "Expected $f.scenario to run by itself" >&2; exit 1; }
done
echo 'Scenario snapshot names and crash reports passed.'
