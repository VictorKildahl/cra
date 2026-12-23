import Foundation

/// Archive ▸ View History (⌘Y), as in Arc (GitHub #590): Chromium's History page, opened in a new
/// tab of the space in use, so it lists that space's profile's browsing history.
///
/// Arc 1.172's MainMenu.nib gives View History the action `viewHistory` ("Show History; History"
/// in the command bar) and the selector `showAllHistory:`, Chromium's history. Its archive of
/// closed tabs is a separate item, View Archive (`viewArchive`), with no key; Cra's is
/// `showArchive`. Cra's ⌘Y opened that archive, which holds closed tabs from every profile, until
/// #590. From an incognito window the page opens in the normal window, as in Chrome
/// (SidebarStore.createTab, #412).
public enum HistoryPage {
    public static let url = "chrome://history"

    /// The key binding that runs it. The id stays `viewArchive`, which ⌘Y has had since the first
    /// keybindings.json, so a shortcut someone gave View History keeps working; Arc's own
    /// `viewArchive` is Cra's `showArchive`.
    public static let action = "viewArchive"

    /// The command bar words for it, Arc's "Show History; History" with Chrome's name for the page.
    public static let triggers = ["history", "show history", "browsing history"]

    /// What ⌘Y does in a Little Window that shows `page` (nil or empty: none yet).
    public enum InLittleWindow: Equatable, Sendable {
        /// History opens in the Little Window, which grows out of its card, as in Arc (#2320).
        case opens
        /// It shows History already and stays as it is.
        case stays
        /// It has a page of its own, which it keeps: History opens in the browser window.
        case browserWindow
    }

    public static func inLittleWindow(showing page: String?) -> InLittleWindow {
        guard let page, !page.isEmpty, page != "about:blank" else { return .opens }
        return isHistory(page) ? .stays : .browserWindow
    }

    static func isHistory(_ page: String) -> Bool { page == url || page.hasPrefix(url + "/") }

    /// The tab ⌘Y goes to instead of opening another. Pressed in an incognito window, which has no history of its own, it is
    /// the History tab used last in the normal window's space, as in Arc (#2320); in a normal window every press opens one.
    public static func reused(fromIncognito: Bool, tabs: [(id: UUID, url: String, lastActive: Date)]) -> UUID? {
        guard fromIncognito else { return nil }
        return tabs.filter { isHistory($0.url) }.max { $0.lastActive < $1.lastActive }?.id
    }
}
