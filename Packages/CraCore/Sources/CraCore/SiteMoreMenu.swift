/// The rows of the site menu's "…" (the address bar's site button, then "…"), in groups between separators.
/// Arc 1.172.2's rows and order, with Cra's "Clear Site Data" after Arc's two clearing rows (#853): the
/// page's whole origin (storage, IndexedDB, service workers and cookies) in one click.
public enum SiteMoreMenu {
    public enum Row: String, Sendable, CaseIterable {
        case clearCache, clearCookies, clearSiteData, manageBoosts, newBoost, manageExtensions, addExtension, allSiteSettings

        public var title: String {
            switch self {
            case .clearCache: L10n.tr("Clear Cache")
            case .clearCookies: L10n.tr("Clear Cookies")
            case .clearSiteData: L10n.tr("Clear Site Data")
            case .manageBoosts: L10n.tr("Manage Boosts…")
            case .newBoost: L10n.tr("New Boost…")
            case .manageExtensions: L10n.tr("Manage Extensions…")
            case .addExtension: L10n.tr("Add Extension…")
            case .allSiteSettings: L10n.tr("All Site Settings")
            }
        }
    }

    public static let groups: [[Row]] = [
        [.clearCache, .clearCookies, .clearSiteData],
        [.manageBoosts, .newBoost],
        [.manageExtensions, .addExtension],
        [.allSiteSettings],
    ]
}
