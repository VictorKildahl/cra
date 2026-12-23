import Foundation

/// Pages deleted on chrome://history: one, several, a search's results or a group's. The page deletes them from the
/// profile's Chromium history, and Cra's own (history.json, the picks learned for ⌘T) follows, as it does for Chrome's
/// Delete browsing data (BrowsingDataClear). Before, ⌘T and history_search still had them.
public enum DeletedHistoryPages {
    /// What Chromium's `urls` table has for a page.
    public struct Visits: Equatable, Sendable {
        public var count: Int
        public var last: Date
        public init(count: Int, last: Date) {
            self.count = count
            self.last = last
        }
    }

    /// History and learned picks once visits to `urls` were deleted on `profile`, and the pages that are gone. A row of
    /// chrome://history is a page on one day, so its visits of other days can be left: `left` has what Chromium still has
    /// of each page. A bookmarked page (every tab in the sidebar is one) keeps its row there with no visits, and is gone
    /// all the same. A page with visits left stays, with Chromium's count and last visit when `profile` is the only one
    /// that visited it; Cra keeps one count for all of a page's profiles, so another's visits aren't taken from it.
    public static func forgetting(_ urls: Set<String>, left: [String: Visits], profile: UUID?, history: [String: HistoryEntry],
                                  ranking: RankingData) -> (history: [String: HistoryEntry], ranking: RankingData, gone: Set<String>) {
        var h = history, r = ranking, gone: Set<String> = []
        for url in urls {
            guard let visits = left[url], visits.count > 0 else {
                (h, r) = SuggestionDeletion.deleting(url, profile: profile, history: h, ranking: r)
                gone.insert(url)
                continue
            }
            guard var e = h[url], e.profiles == [CommandBarProfileScope.key(profile)] else { continue }
            e.visitCount = min(e.visitCount, visits.count)
            e.lastVisit = min(e.lastVisit, visits.last)
            h[url] = e
        }
        return (h, r, gone)
    }
}
