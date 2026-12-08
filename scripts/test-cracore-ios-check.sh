#!/bin/bash
# scripts/test-cracore-ios.sh on a module of two files: a pass is kept and skips the next run, and an API only macOS has
# (ProcessExit's Process got to main this way, 7 Dec 2026) fails it without keeping a pass.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "CraCore iPhone check: $*" >&2; exit 1; }
mkdir -p "$T/src"
echo 'public struct Shared { public init() {}; public var value = 1 }' > "$T/src/Shared.swift"
echo 'public func uses() -> Int { Shared().value }' > "$T/src/Uses.swift"
check() { CRA_CRACORE_IOS_SOURCES="$T/src" CRA_CRACORE_IOS_OK="$T/ok" scripts/test-cracore-ios.sh > "$T/out" 2>&1; }
check || fail "two plain files didn't type-check: $(cat "$T/out")"
grep -q "type-checks" "$T/out" && [ -s "$T/ok" ] || fail "no pass kept: $(cat "$T/out")"
check && grep -q "unchanged" "$T/out" || fail "an unchanged module was checked again: $(cat "$T/out")"
printf 'import Foundation\npublic func run() { _ = Process() }\n' > "$T/src/MacOnly.swift"
pass="$(cat "$T/ok")"
! check || fail "Process, which iOS lacks, type-checked: $(cat "$T/out")"
grep -q "cannot find 'Process' in scope" "$T/out" || fail "the failure wasn't Process: $(cat "$T/out")"
[ "$(cat "$T/ok")" = "$pass" ] || fail "a failing check kept a pass"
echo "CraCore iPhone check: keeps a pass, skips an unchanged module, fails on an API only macOS has"
