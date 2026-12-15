import Foundation

/// The reload menu (Developer Mode's ⌄ after ↻, and a right-click on the toolbar's ↻), row for row as
/// key-action identifiers, a separator between sections: Arc's Refresh and Force Refresh, its Clear Cookies
/// and Refresh with Clear Cache beside it, and Cra's developer items under them (#89).
///
///     Reload ✓, Refresh (Ignore Cache)
///     ──
///     Clear Cookies and Refresh, Clear Cache and Refresh, Clear Site Data and Refresh (Developer Mode only)
///     ──
///     View Source, Developer Tools
///
/// Clear Site Data and Refresh (#853) signs the site out and empties its storage, so the menu lists it only
/// while the page's site is in Developer Mode (Discussion #518). Everywhere else ↻'s right-click keeps
/// Arc's rows; the View menu, the site menu's … and the command bar still have it.
public enum ReloadMenuRows {
    public static let sections: [[String]] = [
        ["reload", "hardReload"],
        ["clearCookies", "clearCache", "clearSiteData"],
        ["viewSource", "devTools"],
    ]

    /// Arc's words for a row where they differ from the menu bar's: "Reload" and "Refresh (Ignore Cache)" (giladgd's Arc
    /// screenshot, #1733) for what the menu bar calls Refresh the Page and Force Refresh the Page. nil: the row keeps its
    /// command's name.
    public static func title(_ id: String) -> String? {
        switch id {
        case "reload": "Reload"
        case "hardReload": "Refresh (Ignore Cache)"
        default: nil
        }
    }

    /// Whether a row shows for a page whose site is, or isn't, in Developer Mode.
    public static func shows(_ id: String, developerMode: Bool) -> Bool {
        id == "clearSiteData" ? developerMode : true
    }

    /// The rows that show, in sections, as the menu draws them.
    public static func shown(developerMode: Bool) -> [[String]] {
        sections.map { $0.filter { shows($0, developerMode: developerMode) } }.filter { !$0.isEmpty }
    }
}
