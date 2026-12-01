import Foundation

/// Settings ▸ Profiles' "Search engine" is the chosen profile's own, as in Arc: each profile's card sets that profile's
/// Chromium default, so only the spaces on it search there (a space's own engine, #306, still comes first). Cra's
/// card set every profile at once (GitHub #1057).
public enum ProfileSearchEngine {
    /// Where Chromium keeps the engine picked on its settings page, as nested keys of a profile's Preferences file.
    public static let preferenceKeys = ["default_search_provider_data", "template_url_data"]

    /// Cra's own engine setting (settings.json `searchEngine`) stands in for a profile that has no engine of its own
    /// yet, and a new profile takes it when it loads. Only Default's pick moves it, so one profile's pick never
    /// reaches another.
    public static func appSettingFollows(profile: UUID?) -> Bool { profile == nil }

    /// Chromium's copy of whichever engine is the profile's default, which it keeps once it has taken a pick (it empties
    /// `template_url_data` then and keeps the pick's GUID).
    public static let mirroredKey = "mirrored_template_url_data"

    /// The engine a profile's Preferences file holds, for a profile that hasn't loaded (Chromium reads the file then):
    /// a pick it hasn't taken yet, else the default it had when it last ran.
    public static func engine(inPreferencesFile data: Data) -> ChromiumSearchEngine? {
        guard let prefs = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let provider = prefs[preferenceKeys[0]] as? [String: Any] else { return nil }
        for key in [preferenceKeys[1], mirroredKey] {
            if let template = provider[key] as? [String: Any], let engine = ChromiumSearchEngine(templateURLData: template) { return engine }
        }
        return nil
    }
}
