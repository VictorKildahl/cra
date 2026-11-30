#!/bin/bash
# Fails when one of Cra's own binaries records an older macOS SDK than the one it was built with.
# AppKit picks its behaviour by the SDK a binary was linked against, so a Cra that says it was
# linked on SDK 14.0 gets macOS 14's window: 0.1.59 showed small, flat traffic lights on macOS 26
# instead of the glass ones (GitHub #876). Xcode 27.2's Swift driver links with --sysroot, and clang
# reads the SDK's version only from -isysroot (or SDKROOT, which Swift Build doesn't pass on), so
# ld wrote the deployment target, 14.0, as the SDK. scripts/build.sh gives the link step -isysroot
# and runs this on what it built.
#
#   scripts/check-sdk-version.sh <binary>...      against `xcrun --sdk macosx --show-sdk-version`
#   CRA_EXPECTED_SDK=27.2 scripts/check-sdk-version.sh <binary>...
set -euo pipefail

[ $# -gt 0 ] || { echo "usage: scripts/check-sdk-version.sh <binary>..." >&2; exit 2; }
expected="${CRA_EXPECTED_SDK:-$(xcrun --sdk macosx --show-sdk-version)}"

old=()
for binary in "$@"; do
  # One sdk line per CPU slice; every slice has to carry the SDK.
  while read -r sdk; do
    if [ "$sdk" != "$expected" ]; then
      old+=("$(basename "$binary") (SDK ${sdk:-none})")
      break
    fi
  done < <(vtool -show-build "$binary" | awk '$1 == "sdk" { print $2; n++ } END { if (!n) print "" }')
done

if [ ${#old[@]} -gt 0 ]; then
  echo "check-sdk-version: linked as if on an SDK other than macOS $expected: ${old[*]}" >&2
  echo "check-sdk-version: AppKit would give Cra that macOS's windows (#876); link with -isysroot <SDK>" >&2
  exit 1
fi
echo "check-sdk-version: $# binaries linked on macOS SDK $expected"
