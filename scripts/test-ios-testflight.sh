#!/bin/bash
# scripts/ios-testflight.sh with stand-in xcodebuild and swift: an upload Apple refuses stops the script.
# On 29 Nov 2026 the export failed twice ("Failed to Use Accounts", then "The train version '0.1.3' is
# closed"), yet the script said "uploaded build …" and then waited 30 minutes for a build that never came.
# It runs on a copy in a scratch repository, so the real build/ios-archive is never touched.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "ios-testflight: $*" >&2; exit 1; }

repo="$T/repo"
mkdir -p "$repo/scripts" "$T/bin"
cp scripts/ios-testflight.sh "$repo/scripts/"
printf '#!/bin/bash\nexit 0\n' > "$repo/scripts/ios-sdk-check.sh"
printf '#!/bin/bash\nexit 0\n' > "$repo/scripts/check-weak-imports.sh"
printf '#!/bin/bash\nexit 0\n' > "$repo/scripts/ios-weak-imports.sh"
chmod +x "$repo/scripts/ios-sdk-check.sh" "$repo/scripts/check-weak-imports.sh" "$repo/scripts/ios-weak-imports.sh"
git -C "$repo" init -q
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one

# xcodebuild: an archive always succeeds; an export does what FAKE_EXPORT says, as Apple's tools print it.
cat > "$T/bin/xcodebuild" <<'SH'
#!/bin/bash
if [[ " $* " == *" archive "* ]]; then
  while [ $# -gt 0 ]; do [ "$1" = -archivePath ] && mkdir -p "$2/Products/Applications/Cra.app"; shift; done
  echo "** ARCHIVE SUCCEEDED **"; exit 0
fi
if [ "$FAKE_EXPORT" = fail ]; then
  echo "error: exportArchive Invalid Pre-Release Train. The train version '0.1.3' is closed for new build submissions."
  echo "** EXPORT FAILED **"; exit 70
fi
echo "Progress 100 %: Upload succeeded."
echo "** EXPORT SUCCEEDED **"
SH
# swift: the status wait, recorded instead of run.
printf '#!/bin/bash\necho "$*" >> "%s/swift-calls"\n' "$T" > "$T/bin/swift"
chmod +x "$T/bin/xcodebuild" "$T/bin/swift"

run() {
  rm -f "$T/swift-calls"
  PATH="$T/bin:$PATH" FAKE_EXPORT="$1" ASC_KEY_PATH=/k.p8 ASC_KEY_ID=K ASC_ISSUER_ID=I \
    "$repo/scripts/ios-testflight.sh" > "$T/out" 2>&1
}

# Apple refuses the upload: the script fails, says so, shows why, and doesn't wait for a build.
if run fail; then fail "a refused upload exited 0: $(cat "$T/out")"; fi
grep -q "uploaded build" "$T/out" && fail "a refused upload said it was uploaded: $(cat "$T/out")"
grep -q "train version '0.1.3' is closed" "$T/out" || fail "Apple's reason wasn't shown: $(cat "$T/out")"
[ -e "$T/swift-calls" ] && fail "a refused upload waited for processing: $(cat "$T/swift-calls")"

# An upload that goes through waits for Apple's verdict on that build.
run ok || fail "an upload that went through failed: $(cat "$T/out")"
grep -q "uploaded build 1" "$T/out" || fail "the upload wasn't reported: $(cat "$T/out")"
grep -q "ios-build-status.swift .* 1$" "$T/swift-calls" || fail "the processing wait didn't run for build 1"

echo "TestFlight upload: a refused export stops the script instead of reporting an upload"
