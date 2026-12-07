#!/bin/bash
# scripts/check-load-paths.sh on made-up apps (GitHub #720): a binary with an rpath into a toolchain and into Xcode 27's
# PackageFrameworks build folder, one in an Xcode
# with a space in its name and one whose name ends in "(GPU)" as Chrome's helpers do, are caught, and stripped they
# pass; @executable_path, /usr/lib/swift and the system's libraries pass as they are.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
echo 'int main(void) { return 0; }' > "$T/main.c"
APP="$T/Test.app/Contents"
mkdir -p "$APP/MacOS" "$APP/Frameworks/Helper (GPU).app/Contents/MacOS"
cc "$T/main.c" -o "$APP/MacOS/Test" -Wl,-rpath,@executable_path/../Frameworks -Wl,-rpath,/usr/lib/swift \
  -Wl,-rpath,/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-6.2/macosx \
  -Wl,-rpath,/Users/runner/work/cra/cra/build/swiftpm-engine-arm64/out/Products/Debug/PackageFrameworks
cc "$T/main.c" -o "$APP/Frameworks/Helper (GPU).app/Contents/MacOS/Helper (GPU)" \
  -Wl,-rpath,"/Applications/Xcode 26.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-6.2/macosx"
fail() { echo "load paths: $*" >&2; exit 1; }

out="$(scripts/check-load-paths.sh "$T/Test.app" 2>&1)" && fail "a toolchain rpath passed the check"
grep -q 'MacOS/Test points outside the app: /Applications/Xcode.app/' <<<"$out" || fail "the app's toolchain rpath wasn't named: $out"
grep -q 'Helper (GPU) points outside the app: /Applications/Xcode 26.app/' <<<"$out" || fail "the helper's wasn't named in full: $out"
grep -q 'MacOS/Test points outside the app: /Users/runner/.*/PackageFrameworks' <<<"$out" || fail "Xcode 27's PackageFrameworks rpath wasn't named: $out"

scripts/check-load-paths.sh --strip "$APP/MacOS/Test" "$APP/Frameworks/Helper (GPU).app/Contents/MacOS/Helper (GPU)"
scripts/check-load-paths.sh "$T/Test.app" || fail "stripped, the app still fails the check"
# A library loaded by an absolute path outside the app and the system (a Homebrew prefix) fails the check too.
echo 'int lib_value(void) { return 0; }' > "$T/lib.c"
cc -dynamiclib "$T/lib.c" -install_name /opt/homebrew/lib/libcratest.dylib -o "$T/libcratest.dylib"
echo 'int lib_value(void); int main(void) { return lib_value(); }' > "$T/uses.c"
mkdir -p "$APP/Frameworks/Uses.app/Contents/MacOS"
cc "$T/uses.c" "$T/libcratest.dylib" -o "$APP/Frameworks/Uses.app/Contents/MacOS/Uses"
out="$(scripts/check-load-paths.sh "$T/Test.app" 2>&1)" && fail "a library loaded from /opt/homebrew passed the check"
grep -q 'Uses points outside the app: /opt/homebrew/lib/libcratest.dylib' <<<"$out" || fail "the library's path wasn't named: $out"
rm -rf "$APP/Frameworks/Uses.app"
# A universal binary lists its toolchain rpath once for each architecture: stripped all the same.
mkdir -p "$APP/Frameworks/Both.app/Contents/MacOS"
cc -arch arm64 -arch x86_64 "$T/main.c" -o "$APP/Frameworks/Both.app/Contents/MacOS/Both" \
  -Wl,-rpath,/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-6.2/macosx
scripts/check-load-paths.sh --strip "$APP/Frameworks/Both.app/Contents/MacOS/Both" || fail "a universal binary's rpaths didn't strip"
scripts/check-load-paths.sh "$T/Test.app" || fail "stripped, the universal binary still fails the check"
otool -l "$APP/MacOS/Test" | grep -q '@executable_path/../Frameworks' || fail "the strip took the bundle's own rpath too"
echo "Load paths: toolchain and PackageFrameworks rpaths caught (spaces and (GPU) names too), stripped, the bundle's own kept"
