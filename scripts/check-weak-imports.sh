#!/bin/bash
# Fails when one of Cra's own binaries (Mac or iPhone) calls a system symbol that a beta of the newest OS can lack.
# Xcode 27.2's SDK back-deploys Foundation's `Date <=` and `Date >=`: a call checks for macOS 27.2 and then calls
# the new symbols, weakly linked. A macOS 27.2 beta that already reports 27.2 but doesn't have them calls address 0:
# 0.1.59 crashed opening the command bar there (crash-date-compare-27-2-beta). iOS 27.2 betas are the same. Compare
# with Date's isAtOrBefore(_:)/isAtOrAfter(_:) (CraCore DateComparison) instead. scripts/build.sh runs this on what
# it built, scripts/ios-testflight.sh on the archive.
#
#   scripts/check-weak-imports.sh <binary>...
set -euo pipefail

[ $# -gt 0 ] || { echo "usage: scripts/check-weak-imports.sh <binary>..." >&2; exit 2; }
# name<TAB>mangled symbol. A future SDK that back-deploys another everyday symbol at its own version goes here.
BANNED=$'Date <=\t_$s10Foundation4DateV2leoiySbAC_ACtFZ\nDate >=\t_$s10Foundation4DateV2geoiySbAC_ACtFZ'

bad=()
for binary in "$@"; do
  imports="$(dyld_info -imports "$binary")"
  while IFS=$'\t' read -r name symbol; do
    if grep -qF " $symbol " <<<"$imports"; then
      bad+=("$(basename "$binary") ($name)")
    fi
  done <<<"$BANNED"
done

if [ ${#bad[@]} -gt 0 ]; then
  echo "check-weak-imports: calls Foundation operators a 27.2 beta lacks: ${bad[*]}" >&2
  echo "check-weak-imports: compare Dates with isAtOrBefore(_:) / isAtOrAfter(_:) (CraCore DateComparison)" >&2
  exit 1
fi
echo "check-weak-imports: $# binaries call no back-deployed Date operators"
