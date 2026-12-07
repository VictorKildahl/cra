import CraCEF
import CraCore
import Foundation

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (Discussion #751): Chromium's per-profile force-dark pref
/// (CraCore DarkWebsites), on in every profile while the switch is on and websites are dark, off otherwise. Chromium
/// keeps it in each profile's Preferences and repaints open pages when it changes. Run when the switch, View ▸
/// Appearance or the Mac's appearance changes, as a profile loads, and on each minute's pass.
@MainActor
enum DarkWebsitesSetting {
    private static var listening = false

    /// What the pref should be now. On Automatic, the Mac's appearance; Light and Dark decide alone.
    static func darkens(_ settings: AppSettings) -> Bool {
        DarkWebsites.darkens(enabled: settings.darkenWebsites, appearance: settings.websiteAppearance,
                             macDark: SystemAppearance.shared.macOSDark)
    }

    static func apply(store: SidebarStore) {
        if !listening {
            listening = true
            ProfileLoads.add { [weak store] path in
                guard let store else { return }
                write(darkens(store.settings), profilePath: path)
            }
        }
        let on = darkens(store.settings)
        let paths: [String?] = [nil] + store.profiles.map {
            AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path
        }
        for path in paths where CraCEFRuntime.loadState(ofProfile: path) == 2 { write(on, profilePath: path) }
    }

    private static func write(_ on: Bool, profilePath: String?) {
        let json = DarkWebsites.json(on)
        guard CraCEFRuntime.preference(DarkWebsites.pref, forProfile: profilePath) != json else { return }
        let ok = CraCEFRuntime.setPreference(DarkWebsites.pref, json: json, forProfile: profilePath)
        CraLog.note("dark websites \(on ? "on" : "off") in \(profilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default"): \(ok ? "set" : "refused")")
    }
}
