#!/bin/bash
# Persistent CommandBar SearchIndex reuse, slice invalidation, cached historyURLSet, and bounded top-K narrowing.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-cmdbar-index.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
cat > "$TEST_DIR/CraEngineStub.swift" <<'EOF'
import Foundation
public enum CraEngineRuntime {
    nonisolated(unsafe) public static var stubHistoryRows: [[String: Any]] = []
    nonisolated(unsafe) public static var stubPreferences: [String: String] = [:]
    nonisolated(unsafe) public static var stubLoadState = 0
    nonisolated(unsafe) public static var stubSeedApplied = true
    nonisolated(unsafe) public static var stubSeedSteps: [[String: String]] = []
    public static func loadState(ofProfile _: String?) -> Int { stubLoadState }
    public static func preference(_ key: String, forProfile _: String?) -> String? { stubPreferences[key] }
    public static func setPreference(_ key: String, json: String, forProfile _: String?) -> Bool {
        stubPreferences[key] = json
        return true
    }
    public static func deleteHistoryURL(_: String, profilePath _: String?) -> Bool { true }
    public static func setExtensionEnabled(_: String, enabled _: Bool, profilePath _: String?) -> Bool { true }
    public static func searchHistory(_: String, profilePath _: String?, maxCount _: Int, completion: @escaping ([[String: Any]]) -> Void) {
        completion(stubHistoryRows)
    }
    public static func seedSiteSearches(_ steps: [[String: String]], profilePath _: String?, completion: @escaping (Bool) -> Void) {
        stubSeedSteps = steps
        completion(stubSeedApplied)
    }
}
EOF
cat > "$TEST_DIR/ExtensionStoreStub.swift" <<'EOF'
import Foundation
final class ExtensionStore {
    struct Entry { let extensionID: String }
    struct Shares { func isShared(_: String) -> Bool { false } }
    static let shared = ExtensionStore()
    static let canShareData = false
    let shares = Shares()
    static func liveExtensionSettings(inProfile _: String) -> [String: Any]? { nil }
    func entries(inProfile _: String) -> [Entry] { [] }
    func setSharedOn(_: Entry, _: Bool) {}
}
EOF
xcrun swiftc -swift-version 5 -emit-module -emit-library -module-name CraEngine \
  "$TEST_DIR/CraEngineStub.swift" -o "$TEST_DIR/libCraEngine.dylib" -Xlinker -install_name -Xlinker @rpath/libCraEngine.dylib \
  -emit-module-path "$TEST_DIR/CraEngine.swiftmodule"
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  -I "$TEST_DIR" -L "$TEST_DIR" -lCraEngine \
  "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Import/*.swift \
  Sources/Cra/Services/SidebarStore.swift Sources/Cra/Services/SidebarIntegrity.swift Sources/Cra/Services/Persistence.swift \
  Sources/Cra/Services/SettingsSyncService.swift Sources/Cra/Services/CloudSyncMirror.swift Sources/Cra/Services/CloudSyncTransport.swift Sources/Cra/Services/EaselFolder.swift Sources/Cra/Services/BundleDirectory.swift \
  Tests/Support/LegacyLiveFolderResults.swift Sources/Cra/Services/FaviconCache.swift Sources/Cra/Services/SafeStorage.swift Sources/Cra/App/EngineFramework.swift \
  Sources/Cra/Services/CraLog.swift Sources/Cra/Services/Scheduler.swift \
  Sources/Cra/App/AppComposition.swift Sources/Cra/App/FeatureFlags.swift \
  Sources/Cra/App/KeyBindings.swift Sources/Cra/Services/KeyboardLayoutCharacters.swift \
  Sources/Cra/Services/SearchSuggestions.swift Sources/Cra/Services/ChromiumHistory.swift \
  Sources/Cra/Services/SearchEngines.swift Sources/Cra/Services/SuggestionEngine.swift \
  "$TEST_DIR/ExtensionStoreStub.swift" \
  Tests/Support/ManualScheduler.swift Tests/CommandBarIndexTests.swift -o "$TEST_DIR/cmdbar-index-tests"
"$TEST_DIR/cmdbar-index-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/cmdbar-index-tests" "$CRA_TEST_KEEP/"
