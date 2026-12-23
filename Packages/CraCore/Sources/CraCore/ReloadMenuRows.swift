import Foundation

/// The reload menu (Developer Mode's ⌄ after ↻, and a right-click on the toolbar's ↻), row for row as
/// key-action identifiers, a separator between sections: Arc's rows, then Cra's developer items (#89).
///
///     Reload ✓, Refresh (Ignore Cache)
///     ──
///     Clear Cookies and Refresh
///     ──
///     View Source, Developer Tools
///
/// Arc 1.177's BrowserNavigationButtons has only "Refresh (Ignore Cache)" and "Clear Cookies and Refresh" beside
/// Reload (read from Victor's own Arc, 15 Dec 2026, the same menu as giladgd's screenshot in #942 and ryansegal1's
/// in #1544). Cra's menu also had Clear Cache and Refresh and, in Developer Mode, Clear Site Data and Refresh
/// (#853, Discussion #518); Victor (15 Dec, #1733): "do what Arc does". Both stay in the View menu, the site
/// menu's … and the command bar.
public enum ReloadMenuRows {
    public static let sections: [[String]] = [
        ["reload", "hardReload"],
        ["clearCookies"],
        ["viewSource", "devTools"],
    ]

    /// Arc's words for a row where they differ from the menu bar's: "Reload" and "Refresh (Ignore Cache)" (giladgd's Arc
    /// screenshot, #1733) for what the menu bar calls Refresh the Page and Force Refresh the Page. nil: the row keeps its
    /// command's name.
    public static func title(_ id: String) -> String? {
        switch id {
        case "reload": L10n.tr("Reload")
        case "hardReload": L10n.tr("Refresh (Ignore Cache)")
        default: nil
        }
    }

    /// The rows that show, in sections, as the menu draws them: the same in and out of Developer Mode since Arc's
    /// menu has no row that depends on it (#1733).
    public static func shown(developerMode: Bool) -> [[String]] { sections }
}
