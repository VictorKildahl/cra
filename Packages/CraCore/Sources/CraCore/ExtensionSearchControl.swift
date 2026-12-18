import Foundation

/// Which extension sets a profile's default search engine (GitHub #1987). An extension whose manifest has
/// `chrome_settings_overrides.search_provider` with `is_default` (the Kagi Search extension, which Arc's import brings
/// along) holds Chromium's `default_search_provider_data.template_url_data` as its own value, kept in its
/// `extensions.settings.<id>.preferences` under that whole name (ExtensionPrefsHelper::SetExtensionControlledPref). The
/// user's pick can't be written while it does (`IsUserModifiable()` is false), so Settings asks to turn the extension
/// off, as Chrome's settings page offers "Turn off". Of several, Chromium applies the most recently installed or updated
/// enabled one (as ExtensionProxyControl).
public enum ExtensionSearchControl {
    /// Chromium's pref for the default search engine (DefaultSearchManager::kDefaultSearchProviderDataPrefName).
    public static let pref = "default_search_provider_data.template_url_data"

    /// The extension in `enabled` whose search engine the profile uses, nil when none sets one. `settings` is a
    /// profile's `extensions.settings`.
    public static func controller(settings: [String: Any], enabled: Set<String>) -> String? {
        settings.compactMap { id, value -> (id: String, time: Int64)? in
            guard enabled.contains(id), let s = value as? [String: Any] else { return nil }
            let set = ((s["preferences"] as? [String: Any])?[pref] ?? (s["regular_only_preferences"] as? [String: Any])?[pref])
            guard set is [String: Any] else { return nil }
            let time = (s["last_update_time"] as? String).flatMap { Int64($0) } ?? (s["last_update_time"] as? NSNumber)?.int64Value ?? 0
            return (id, time)
        }
        .max { ($0.time, $0.id) < ($1.time, $1.id) }?.id
    }

    /// Whether picking `picked` in a profile whose engine is `current` has to turn `controller` off first: only a
    /// different engine does. Picking the extension's own again changes nothing.
    public static func mustTurnOff(controller: String?, current: String, picked: String) -> Bool {
        controller != nil && current != picked
    }
}
