import Foundation

/// The find bar over a tab that loads another page (a link, a form, a redirect). The load ends the bar's search as it
/// starts (BrowserManager), so no count stands for the page that went, and the bar keeps its words. Once the new page
/// has loaded, the bar searches it for those words again, so its count and highlights show without a change to the
/// words. Before, the bar showed no matches until the words changed. One search per load: a page's frames that end
/// loading again and again search nothing more.
public struct FindAfterLoad: Equatable, Sendable {
    /// The tab whose load ended the bar's search, until that load ends.
    public private(set) var stoppedIn: UUID?

    public init() {}

    /// A load, or a new address, in `tab` ended the search the bar had running there.
    public mutating func loadStopped(_ tab: UUID) { stoppedIn = tab }

    /// A search started since (typing, ⌘G): its results stand, and the load's end searches nothing.
    public mutating func searched() { stoppedIn = nil }

    /// The load in `tab` ended: true once for the load that ended the bar's search there, then not again until another
    /// load ends a search.
    public mutating func loadEnded(_ tab: UUID) -> Bool {
        guard stoppedIn == tab else { return false }
        stoppedIn = nil
        return true
    }

    /// Whether a load in the bar's tab is another page, which ends the bar's search there: a main-frame navigation started
    /// since the search (`navigationNow`, CraBrowser.navigationStarts, against `searchedOn`). A frame's load (an ad, a
    /// widget, every second or two on some sites) is the same page, and leaves the search and its count as they are.
    public static func loadEndsSearch(navigationNow: Int, searchedOn: Int?) -> Bool {
        searchedOn.map { $0 != navigationNow } ?? true
    }

    /// Whether the bar searches the loaded page of `tab` again: the bar is up over that tab, which is the one shown, its
    /// field holds words, and typing finds (in an Ask on Page conversation the field holds a question).
    public static func searchesAgain(loaded tab: UUID, barShown: Bool, barTab: UUID?, shownTab: UUID?, query: String,
                                     findsWhileTyping: Bool) -> Bool {
        barShown && findsWhileTyping && barTab == tab && shownTab == tab
            && !query.replacingOccurrences(of: "\r", with: "").isEmpty
    }

    /// Whether the bar over a tab closes as the tab's address goes from `old` to `new`: Arc's closes whenever its tab's
    /// address changes (a link, a form, an address typed, back or forward, and a jump to an anchor on the same page too)
    /// and stays through a reload (#2149; measured in Arc 1.178.2, 20 Dec 2026).
    public static func closesBar(leaving old: String?, for new: String) -> Bool {
        guard let old, !old.isEmpty else { return false }
        return old != new
    }
}
