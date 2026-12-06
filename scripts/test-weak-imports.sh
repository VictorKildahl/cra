#!/bin/bash
# No Cra binary calls Foundation's back-deployed Date <= / >= (crash-date-compare-27-2-beta). Xcode 27.2's SDK makes a
# Date <= check for macOS 27.2 and call a new, weakly linked symbol; a 27.2 beta without it called address 0, and 0.1.59
# crashed opening the command bar.
#   1. A probe built like Cra that compares Dates with `<=` and `>=` is caught by scripts/check-weak-imports.sh,
#      on an SDK that back-deploys them (27.2 and later; an older SDK has nothing to catch).
#   2. The same comparisons written as CraCore's isAtOrBefore/isAtOrAfter (through `<`) pass it.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "Date operators: $*" >&2; exit 1; }
source scripts/swift-sdk-args.sh

# Build both probes as two targets in one SwiftPM package (one manifest evaluation and one build invocation).
mkdir -p "$T/pkg/Sources/Ops" "$T/pkg/Sources/Safe"
cat > "$T/pkg/Package.swift" <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Probe", platforms: [.macOS(.v14)], targets: [
    .executableTarget(name: "Ops"),
    .executableTarget(name: "Safe"),
])
PKG
printf 'import Foundation\nlet a = Date(), b = Date(timeIntervalSinceNow: Double(CommandLine.arguments.count))\nprint(a <= b, a >= b)\n' \
  > "$T/pkg/Sources/Ops/main.swift"
printf 'import Foundation\nlet a = Date(), b = Date(timeIntervalSinceNow: Double(CommandLine.arguments.count))\nprint(!(b < a), !(a < b))\n' \
  > "$T/pkg/Sources/Safe/main.swift"

SCRATCH="$ROOT/build/probe-weak-imports"
mkdir -p "$SCRATCH"
(cd "$T/pkg" && swift build -c release --disable-index-store --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}" >"$T/build.log" 2>&1) ||
  { tail -20 "$T/build.log" >&2; fail "the probes didn't build"; }
BIN="$SCRATCH/$(uname -m)-apple-macosx/release"
[ -x "$BIN/Ops" ] || BIN="$(cd "$T/pkg" && swift build -c release --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}" --show-bin-path)"
OPS="$BIN/Ops"
SAFE="$BIN/Safe"
[ "$("$OPS")" = "$("$SAFE")" ] || fail "the probes disagree: $("$OPS") vs $("$SAFE")"

"$ROOT/scripts/check-weak-imports.sh" "$SAFE" >/dev/null || fail "a probe comparing Dates through < failed the check"
SDK="$(xcrun --sdk macosx --show-sdk-version)"
if dyld_info -imports "$OPS" | grep -q 'DateV2leoiy'; then
  out="$("$ROOT/scripts/check-weak-imports.sh" "$OPS" 2>&1)" && fail "a probe calling Foundation's Date <= passed the check"
  grep -q 'Ops (Date <=) Ops (Date >=)' <<<"$out" || fail "the check didn't name both operators: $out"
  echo "Date operators: on SDK $SDK, a Date <= / >= is caught and comparing through < passes"
else
  echo "Date operators: SDK $SDK doesn't back-deploy Date <= / >=; comparing through < passes"
fi
