import Foundation

/// The rows under Arc Search's empty search field, without a header (#591): the Mac's pinned tabs, and when
/// they don't fill the list, the phone's recently closed tabs. Never the phone's open tabs, which the tab
/// switcher already shows. Arc Search, as jefvel found it (PR #910, 28 Nov 2026): with five or six pinned tabs
/// the list is only those; with fewer, pages from recent history fill it.
public enum MobileRecentTabs {
    public struct Row: Equatable {
        /// A Mac tab opens as a new tab; a closed phone tab comes back from the archive.
        public enum Source: Equatable { case mac, closed(UUID) }
        public var title: String
        public var url: String
        public var source: Source
    }

    /// The Mac's tabs are the pinned ones its synced Spaces list, folders and splits included
    /// (`MobileSpaces.tabsWithPlace(in:)`): not its Today tabs, and not its favorites, which Arc Sync never
    /// brought over (ATH3 in docs/arc-search-reference.md). The most recently used come first, then the
    /// ones never used, in the sidebar's order. Closed phone tabs follow, newest first (the archive keeps no
    /// incognito tab), leaving out a page that is open in a normal tab on the phone. A page listed twice, whatever its scheme,
    /// "www.", host case, trailing slash, fragment or default port (80 or 443) (`MobileSuggestions.pageKey`),
    /// shows once; another port is another page.
    public static func rows(open: [MobileTab], archived: [MobileTab], mac: SidebarDocument?,
                            limit: Int = MobileSearchSheet.visibleRows) -> [Row] {
        let pinned = (mac.map(MobileSpaces.tabsWithPlace(in:)) ?? []).filter { $0.pinned && !$0.tab.url.isEmpty }
        let ordered = pinned.enumerated().sorted { a, b in
            switch (a.element.tab.timeLastActiveAt, b.element.tab.timeLastActiveAt) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element)
        // Only normal tabs: a private tab is a world apart, as the archive, which keeps none, has it. A page open in
        // private hid its closed normal tab, which then came back from nowhere, and the gap hinted at it (#1213).
        let openKeys = Set(open.filter { !$0.isIncognito && !$0.url.isEmpty }.map { MobileSuggestions.pageKey($0.url) })
        let closed = archived.filter { !$0.isIncognito && !$0.url.isEmpty && !openKeys.contains(MobileSuggestions.pageKey($0.url)) }
            .sorted { $0.lastActive > $1.lastActive }
        let candidates = ordered.map { Row(title: MobileSpaces.tabTitle(item: $0.item, tab: $0.tab), url: $0.tab.url, source: .mac) }
            + closed.map { Row(title: $0.displayTitle, url: $0.url, source: .closed($0.id)) }
        var seen = Set<String>()
        return Array(candidates.filter { seen.insert(MobileSuggestions.pageKey($0.url)).inserted }.prefix(max(0, limit)))
    }
}
