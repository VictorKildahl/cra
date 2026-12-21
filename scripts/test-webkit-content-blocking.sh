#!/bin/bash
# Lazy WebKitContentBlocking and on-demand standard BlockLists loading in a fresh process.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-webkit-content-blocking.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
cat > "$TEST_DIR/CraEngine.swift" <<'EOF'
import Foundation

public enum CraEngineRuntime {
    public static func responds(to _: Selector) -> Bool { false }
    public static func setContentBlockingPausedHosts(_: [String]) {}
    public static func liveBrowserCount() -> Int { 0 }
    public static func synchronizeBundledNetworkFilter() {}
    public static func setBlockedDomains(_: [String]) {}
}
EOF
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  "$TEST_DIR/CraEngine.swift" -o "$TEST_DIR/libCraEngine.dylib" \
  -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  -Xlinker -rpath -Xlinker @executable_path \
  Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/Services/BlockLists.swift \
  Sources/Cra/Services/WebKit/WebKitContentBlocking.swift \
  Tests/WebKitContentBlockingTests.swift -o "$TEST_DIR/webkit-content-blocking-tests"
CRA_DATA_DIR="$TEST_DIR/data" \
  CRA_STANDARD_YOUTUBE_LISTS="https://example.test/youtube-rules.txt" \
  CRA_STANDARD_POPUP_LISTS="https://example.test/popup-rules.txt" \
  "$TEST_DIR/webkit-content-blocking-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/webkit-content-blocking-tests" "$CRA_TEST_KEEP/"
