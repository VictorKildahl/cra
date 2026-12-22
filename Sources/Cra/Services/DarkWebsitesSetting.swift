import CraEngine
import CraCore
import Foundation

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (Discussion #751) and engine-level Adaptive Dark Mode
/// (Safari 27.3 design): when the Chromium engine exposes `setAdaptiveDarkMode:everywhere:sites:lightSubdomainHosts:`,
/// pushes the per-WebContents policy so Blink's paint-time DarkModeFilter darkens eligible light pages with zero
/// DOM/CSS injection and live per-site opt-in/opt-out. On older prebuilt engines without that selector, falls back
/// to Chromium's per-profile `webkit.webprefs.force_dark_mode_enabled` pref.
@MainActor
enum DarkWebsitesSetting {
    private static var listening = false
    private static var lastSentPlan: AdaptiveDarkPolicy.Plan?
    private static var resetProfiles: Set<String> = []

    /// Whether the loaded Chromium framework includes Cra's per-WebContents Adaptive Dark Mode hook.
    static var engineSupportsAdaptiveDark: Bool {
        CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setAdaptiveDarkMode(_:everywhere:sites:lightSubdomainHosts:)))
    }

    /// What the legacy per-profile pref should be now. On Automatic, the Mac's appearance; Light and Dark decide alone.
    static func darkens(_ settings: AppSettings) -> Bool {
        DarkWebsites.darkens(enabled: settings.darkenWebsites, appearance: settings.websiteAppearance,
                             macDark: SystemAppearance.shared.macOSDark)
    }

    static func plan(_ settings: AppSettings) -> AdaptiveDarkPolicy.Plan {
        settings.adaptiveDarkPlan(macDark: SystemAppearance.shared.macOSDark)
    }

    /// What Chromium's per-profile force-dark pref should hold. From engine -30 the engine decides per page, but only once
    /// Cra hands it a plan; until then Chromium reads this pref, which Cra 0.1.70 and older saved as true with Dark websites
    /// on. So on such an engine it is always false, and a copy whose plan is all off never darkens a page.
    static func legacyPref(_ settings: AppSettings) -> Bool {
        engineSupportsAdaptiveDark ? false : darkens(settings)
    }

    static func apply(store: SidebarStore) {
        if !listening {
            listening = true
            ProfileLoads.add { [weak store] path in
                guard let store else { return }
                resetProfiles.remove(path)
                write(legacyPref(store.settings), profilePath: path)
            }
        }
        let on = legacyPref(store.settings)
        let paths = store.chromiumProfilePaths  // a tab container's folder too (#1535)
        for path in paths where CraEngineRuntime.loadState(ofProfile: path) == 2 { write(on, profilePath: path) }
        if engineSupportsAdaptiveDark {
            let next = plan(store.settings)
            // An install that never enables global or per-site dark websites never needs to install the engine hook.
            if lastSentPlan == nil && !next.everywhere && next.sites.isEmpty && next.lightSubdomainHosts.isEmpty {
                return
            }
            guard next != lastSentPlan else { return }
            lastSentPlan = next
            let sites = next.sites.mapValues { NSNumber(value: $0) }
            CraEngineRuntime.setAdaptiveDarkMode(next.dark,
                                              everywhere: next.everywhere,
                                              sites: sites,
                                              lightSubdomainHosts: next.lightSubdomainHosts)
            CraLog.note("adaptive dark mode: dark=\(next.dark ? 1 : 0) everywhere=\(next.everywhere ? 1 : 0) sites=\(next.sites.count) lightSubdomains=\(next.lightSubdomainHosts.count)")
        }
    }

    private static func write(_ on: Bool, profilePath: String?) {
        let key = profilePath ?? ""
        let name = profilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default"
        switch DarkWebsites.prefChange(on) {
        case .set(let json):
            resetProfiles.remove(key)
            guard CraEngineRuntime.preference(DarkWebsites.pref, forProfile: profilePath) != json else { return }
            let ok = CraEngineRuntime.setPreference(DarkWebsites.pref, json: json, forProfile: profilePath)
            CraLog.note("dark websites on in \(name): \(ok ? "set" : "refused")")
        case .reset:
            guard !resetProfiles.contains(key) else { return }
            // Chromium's default, which chrome://flags' Auto Dark Mode for Web Contents sets (#1831), not a false of Cra's.
            let before = CraEngineRuntime.preference(DarkWebsites.pref, forProfile: profilePath)
            let ok = CraEngineRuntime.resetPreference(DarkWebsites.pref, forProfile: profilePath)
            let after = CraEngineRuntime.preference(DarkWebsites.pref, forProfile: profilePath)
            if ok { resetProfiles.insert(key) }
            if before != after || !ok { CraLog.note("dark websites off in \(name): \(ok ? "default \(after ?? "none")" : "refused")") }
        }
    }
}
