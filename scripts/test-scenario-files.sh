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
echo 'Scenario snapshot names and crash reports passed.'
