import Foundation

/// 1Password connects its extension to its Mac app only in the browsers on its own list, and Cra isn't on it: the helper Cra
/// starts (KnownNativeHosts.onePassword) answers "UnknownBrowser" until the person adds Cra in 1Password's settings, and the
/// extension asks them to sign in on the web as if the app weren't there (#2817). Cra can't add itself, so it says so once, as
/// the extension comes in on a Mac with the app, and shows the steps.
public enum OnePasswordHint {
    /// 1Password's extensions, as its helper knows them: the Web Store's, its beta and nightly, and Edge's.
    public static let extensionIDs = Set(KnownNativeHosts.onePassword.allowedOrigins.compactMap { URLComponents(string: $0)?.host })

    /// Whether to say it now: one of them wasn't in any profile `before` and is `now`, the app is on this Mac, and it wasn't
    /// said before (`told`).
    public static func isDue(before: Set<String>, now: Set<String>, appInstalled: Bool, told: Bool) -> Bool {
        appInstalled && !told && before.isDisjoint(with: extensionIDs) && !now.isDisjoint(with: extensionIDs)
    }

    public static var text: String { L10n.tr("Add Cra in 1Password to connect its app") }
    public static var button: String { L10n.tr("Show How") }
    /// The help centre's steps.
    public static let help = SiteLinks.tagged("https://crabrowser.app/help/1password", from: .onePassword)
}
