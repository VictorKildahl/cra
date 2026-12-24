import CraEngine
import Foundation

/// Arc's site searches into every profile's Chromium keywords, once (SiteSearchSeed, #2563): at launch, and as a profile
/// loads, so its search engines page lists them before its command bar first opens.
@MainActor
enum SiteSearchSeeding {
    private static var listening = false

    /// Whether the loaded Chromium framework has the bridge call: an older one seeds nothing, and Arc's list stands in.
    static var engineSeeds: Bool {
        CraEngineRuntime.responds(to: #selector(CraEngineRuntime.seedSiteSearches(_:profilePath:completion:)))
    }

    static func apply(store: SidebarStore) {
        guard engineSeeds else { return }
        SearchEngines.shared.engineSeedsSiteSearches = true
        if !listening {
            listening = true
            ProfileLoads.add { path in SearchEngines.shared.seedSiteSearches(profilePath: path) }
        }
        // A tab container's folder (#1535) has a keywords table of its own too.
        for path in store.chromiumProfilePaths where CraEngineRuntime.loadState(ofProfile: path) == 2 {
            SearchEngines.shared.seedSiteSearches(profilePath: path)
        }
    }
}
