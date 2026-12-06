import Foundation

/// Whether a title the tab's page sets names the tab: its saved title, a pinned tab's home name. A load that fails
/// shows the engine's error page, titled with the failed page's host (Chromium's "This site can't be reached",
/// WebKitBrowser.errorPage). The tab saved that host as its name, and showed it after a relaunch or a sleep even
/// though the page had a name of its own. Arc's row shows the host while the error page shows, keeps the saved title
/// of the last page that loaded, and shows it once the page loads again (Arc 1.177, 5 Dec 2026): the error page's
/// title only shows in the row (SidebarItem.notePageTitle). A tab that never loaded a page saves no title, so after a
/// relaunch its row shows the address's host (SidebarItem.displayTitle), as before.
public struct ErrorPageTitle: Equatable, Sendable {
    /// The engine shows its error page: from the failure until another page starts.
    public private(set) var showsErrorPage = false

    public init() {}

    /// The main frame's load failed: the error page follows. Both engines report the failure after the failed page
    /// started and before the error page sets its title.
    public mutating func failed() {
        showsErrorPage = true
    }

    /// Another page starts (a new document, not the page's own address moving): its titles name the tab again, and
    /// the row shows the saved title until it sets one (SidebarItem.errorPageTitle goes).
    public mutating func leaves() {
        showsErrorPage = false
    }

    /// Whether a title the page sets now names the tab, rather than showing in the row only.
    public var namesTab: Bool { !showsErrorPage }
}
