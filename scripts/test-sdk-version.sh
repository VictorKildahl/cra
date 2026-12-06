#!/bin/bash
# Cra's binaries record the SDK they were built with (GitHub #876). 0.1.59, built with Xcode 27.2, recorded SDK 14.0
# (the deployment target), so AppKit gave it macOS 14's flat, small traffic lights on macOS 26.
#   1. A SwiftPM package like Cra's (.macOS(.v14), AppKit) built with scripts/build.sh's SWIFT_SDK_ARGS records this
#      Mac's SDK. Without them, Xcode 27.2's `swift build` writes 14.0 and this fails.
#   2. scripts/check-sdk-version.sh catches a binary that records another SDK, and names it.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "SDK version: $*" >&2; exit 1; }
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"

mkdir -p "$T/pkg/Sources/Probe"
cat > "$T/pkg/Package.swift" <<'EOF'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Probe", platforms: [.macOS(.v14)], targets: [.executableTarget(name: "Probe")])
EOF
echo 'import AppKit; print(NSApplication.shared.isActive)' > "$T/pkg/Sources/Probe/main.swift"

source scripts/swift-sdk-args.sh
SCRATCH="$ROOT/build/probe-sdk-version"
mkdir -p "$SCRATCH"
(cd "$T/pkg" && swift build -c release --disable-index-store --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}" >"$T/build.log" 2>&1) ||
  { tail -20 "$T/build.log" >&2; fail "the probe package didn't build"; }
PROBE="$SCRATCH/$(uname -m)-apple-macosx/release/Probe"
[ -x "$PROBE" ] || PROBE="$(cd "$T/pkg" && swift build -c release --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}" --show-bin-path)/Probe"
recorded="$(vtool -show-build "$PROBE" | awk '$1 == "sdk" { print $2; exit }')"
[ "$recorded" = "$SDK_VERSION" ] || fail "built like Cra, the probe records SDK $recorded, not this Mac's $SDK_VERSION"
"$ROOT/scripts/check-sdk-version.sh" "$PROBE" >/dev/null || fail "check-sdk-version.sh failed a binary on this Mac's SDK"

# A binary that records macOS 14.0 as its SDK, as 0.1.59's Cra did.
vtool -set-build-version macos 14.0 14.0 -replace -output "$T/Old" "$PROBE" 2>/dev/null
out="$("$ROOT/scripts/check-sdk-version.sh" "$PROBE" "$T/Old" 2>&1)" && fail "a binary on SDK 14.0 passed the check"
grep -q 'Old (SDK 14.0)' <<<"$out" || fail "the check didn't name the old binary: $out"
grep -q 'Probe' <<<"$out" && fail "the check named the good binary too: $out"
echo "SDK version: built like Cra, a package records macOS SDK $SDK_VERSION; a binary on SDK 14.0 is caught"
