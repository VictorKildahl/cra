#!/bin/bash
# scripts/swift-bin-path.sh: SwiftPM's --show-bin-path is asked once per Xcode and arguments, and again whenever either
# changes or the path it gave is gone; scripts/build.sh and scripts/dev.sh take the bin folder from it.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "swift bin path: $*" >&2; exit 1; }
mkdir -p "$T/bin" "$T/Xcode.app/Contents/Developer" "$T/pkg" "$T/products/a" "$T/products/b"
# A swift that counts the times it's asked and answers from $T/answer.
cat > "$T/bin/swift" <<SH
#!/bin/bash
echo "\$*" >> "$T/asked"
cat "$T/answer"
SH
chmod +x "$T/bin/swift"
echo '<plist><string>27.2</string></plist>' > "$T/Xcode.app/Contents/version.plist"
export PATH="$T/bin:$PATH" DEVELOPER_DIR="$T/Xcode.app/Contents/Developer"
source scripts/swift-bin-path.sh
asked() { [ -f "$T/asked" ] && wc -l < "$T/asked" | tr -d ' ' || echo 0; }
cd "$T/pkg"
echo "$T/products/a" > "$T/answer"

[ "$(swift_bin_path -c debug --arch arm64)" = "$T/products/a" ] && [ "$(asked)" = 1 ] || fail "the first call didn't ask SwiftPM"
grep -q -- '-c debug --arch arm64 build --show-bin-path\|build -c debug --arch arm64 --show-bin-path' "$T/asked" ||
  fail "SwiftPM wasn't asked with the build's arguments: $(cat "$T/asked")"
[ "$(swift_bin_path -c debug --arch arm64)" = "$T/products/a" ] && [ "$(asked)" = 1 ] || fail "the same arguments asked again"
# Other arguments are another answer.
echo "$T/products/b" > "$T/answer"
[ "$(swift_bin_path -c release --arch arm64)" = "$T/products/b" ] && [ "$(asked)" = 2 ] || fail "other arguments weren't asked"
# Another Xcode: asked again, whatever it was told before.
echo '<plist><string>27.3</string></plist>' > "$T/Xcode.app/Contents/version.plist"
[ "$(swift_bin_path -c debug --arch arm64)" = "$T/products/b" ] && [ "$(asked)" = 3 ] || fail "a new Xcode didn't ask again"
# The folder it gave is gone: asked again.
rm -rf "$T/products/b"; mkdir -p "$T/products/c"; echo "$T/products/c" > "$T/answer"
[ "$(swift_bin_path -c debug --arch arm64)" = "$T/products/c" ] && [ "$(asked)" = 4 ] || fail "a gone path wasn't asked again"
# Another package folder (a worktree) has its own answers.
mkdir -p "$T/other" && cd "$T/other"
[ "$(swift_bin_path -c debug --arch arm64)" = "$T/products/c" ] && [ "$(asked)" = 5 ] || fail "another package folder reused an answer"
# SwiftPM failing fails the call.
cd "$T/pkg"; printf '#!/bin/bash\nexit 1\n' > "$T/bin/swift"
swift_bin_path -c debug --arch x86_64 >/dev/null 2>&1 && fail "a failed SwiftPM call passed"
grep -q swift_bin_path "$ROOT/scripts/build.sh" && grep -q swift_bin_path "$ROOT/scripts/dev.sh" ||
  fail "build.sh and dev.sh don't take the bin folder from swift_bin_path"
echo "swift bin path: asked once per Xcode, arguments and package; again when the path is gone"
