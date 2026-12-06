import Foundation

/// Whether a title the tab's page sets names the tab: its saved title, a pinned tab's home name. A load that fails
/// shows the engine's error page, titled with the failed page's host (Chromium's "This site can't be reached",
/// WebKitBrowser.errorPage). The tab saved that host as its name, and showed it after a relaunch or a sleep even
/// though the page had a name of its own. Arc's row shows the host while the error page shows, keeps the saved title
/// of the last page that loaded, and shows it once the page loads again (Arc 1.177, 5 Dec 2026): the error page's
/// title only shows in the row (SidebarItem.notePageTitle). A tab that never loaded a page saves no title, so after a
/// relaunch its row shows the address's host (SidebarItem.displayTitle), as before.
public struct ErrorPageTitle: Equatable, Sendable {
    /// The engine shows its error page: from the failure until another page commits.
    public private(set) var showsErrorPage = false
    /// Another page started since the failure, so the next commit is that page's.
    private var startedSinceFailure = false

    public init() {}

    /// The main frame's load failed: the error page follows. Both engines report the failure after the failed page
    /// started and before the error page sets its title.
    public mutating func failed() {
        showsErrorPage = true
        startedSinceFailure = false
    }

    /// Another page starts (a new document, not the page's own address moving). The error page stays until that page
    /// commits: Chrome loads a failed page again 1 s, 5 s and 30 s after its error page shows (NetErrorAutoReloader),
    /// and gives that load up, with nothing committed, when it fails the same way.
    public mutating func leaves() {
        startedSinceFailure = true
    }

    /// A page committed. One that started after the failure ends the error page: its titles name the tab again, and
    /// the row shows the saved title until it sets one (SidebarItem.errorPageTitle goes). Safari's engine commits its
    /// error page after the failure with no start of its own (WebKitBrowser.failed), and that commit keeps it.
    public mutating func committed() {
        if startedSinceFailure { showsErrorPage = false }
    }

    /// Whether a title the page sets now names the tab, rather than showing in the row only.
    public var namesTab: Bool { !showsErrorPage }

    /// The error page's title, as both engines' error pages have it: the failed page's host, or its whole address
    /// when it has none (Chromium's LocalizedError). The row shows it from the failure on: the engine reports no title
    /// that is the one it reported last (CraBrowser.pageTitleChanged), so an error page after another one on the same
    /// host sets none.
    public static func title(failedURL: String) -> String {
        guard let url = URL(string: failedURL), let host = url.host, !host.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return failedURL }
        return IDNDisplay.host(host)
    }
}
