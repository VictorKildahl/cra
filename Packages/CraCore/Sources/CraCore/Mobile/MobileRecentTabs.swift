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
        /// When the page was last used: a Mac tab picked on the Mac, a phone tab closed. A swipe away holds until then.
        public var lastUsed: Date?

        public init(title: String, url: String, source: Source, lastUsed: Date?) {
            self.title = title
            self.url = url
            self.source = source
            self.lastUsed = lastUsed
        }
    }

    /// The most pages a swipe away is remembered for, the newest kept.
    public static let maxDismissed = 100

    /// `dismissed` with `row`'s page swiped away at `now` (#1407): Remove on a row under the empty field, as Arc Search's
    /// links there could be swiped away. It leaves the list until the page is used again (`rows(dismissed:)`); the Mac's tab
    /// stays pinned and the closed tab stays in the archive. Keyed by `MobileSuggestions.pageKey`.
    public static func dismissing(_ row: Row, at now: Date, from dismissed: [String: Date]) -> [String: Date] {
        var next = dismissed
        next[MobileSuggestions.pageKey(row.url)] = now
        guard next.count > maxDismissed else { return next }
        return Dictionary(uniqueKeysWithValues: next.sorted { $0.value > $1.value }.prefix(maxDismissed).map { ($0.key, $0.value) })
    }

    /// The Mac's tabs are the pinned ones its synced Spaces list, folders and splits included
    /// (`MobileSpaces.tabsWithPlace(in:)`): not its Today tabs, and not its favorites, which Arc Sync never
    /// brought over (ATH3 in docs/arc-search-reference.md). The most recently used come first, then the
    /// ones never used, in the sidebar's order. Closed phone tabs follow, newest first (the archive keeps no
    /// incognito tab), leaving out a page that is open in a normal tab on the phone. A page listed twice, whatever its scheme,
    /// "www.", host case, trailing slash, fragment or default port (80 or 443) (`MobileSuggestions.pageKey`),
    /// shows once; another port is another page. A page swiped away (`dismissed`, `dismissing(_:at:from:)`) is left out
    /// until it is used again after the swipe, and the next one takes its place.
    public static func rows(open: [MobileTab], archived: [MobileTab], mac: SidebarDocument?, dismissed: [String: Date] = [:],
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
        let candidates = ordered.map { Row(title: MobileSpaces.tabTitle(item: $0.item, tab: $0.tab), url: $0.tab.url, source: .mac,
                                           lastUsed: $0.tab.timeLastActiveAt) }
            + closed.map { Row(title: $0.displayTitle, url: $0.url, source: .closed($0.id), lastUsed: $0.lastActive) }
        var seen = Set<String>()
        return Array(candidates.filter { row in
            let key = MobileSuggestions.pageKey(row.url)
            guard seen.insert(key).inserted else { return false }
            guard let swiped = dismissed[key] else { return true }
            return (row.lastUsed ?? .distantPast) > swiped
        }.prefix(max(0, limit)))
    }
}
