import Foundation

/// Pages deleted on chrome://history: one, several, a search's results or a group's. The page deletes them from the
/// profile's Chromium history, and Cra's own (history.json, the picks learned for ⌘T) follows, as it does for Chrome's
/// Delete browsing data (BrowsingDataClear). Before, ⌘T and history_search still had them.
public enum DeletedHistoryPages {
    /// The visits a Chromium History has left of a page.
    public struct Visits: Equatable, Sendable {
        public var count: Int
        public var last: Date
        public init(count: Int, last: Date) {
            self.count = count
            self.last = last
        }
    }

    /// The query a Chromium History answers with the visits it has left of `url`, no row when it has none. Only those
    /// chrome://history lists count, so a page stays exactly as long as it can be deleted there: the end of a redirect
    /// chain (0x20000000), not a page in a frame (3 and 4) nor a keyword search's (10). The visits themselves say it:
    /// `visit_count` leaves reloads out, so a page opened on Monday and reloaded on Tuesday is at 0 once Monday's row is
    /// deleted, and a bookmarked page (every tab in the sidebar is one) keeps its `urls` row with no visits.
    public static func query(_ url: String) -> String {
        """
        SELECT u.visit_count AS visit_count, MAX(v.visit_time) AS last_visit_time FROM urls u JOIN visits v ON v.url = u.id
        WHERE u.url = '\(url.replacingOccurrences(of: "'", with: "''"))'
          AND (v.transition & 0x20000000) != 0 AND (v.transition & 0xFF) NOT IN (3, 4, 10) GROUP BY u.id
        """
    }

    /// The row `query` answers with, if any; a page only reloaded since has at least the one visit.
    public static func visits(_ row: [String: Any]?) -> Visits? {
        guard let row, let count = row["visit_count"] as? Int64, let last = row["last_visit_time"] as? Int64 else { return nil }
        return Visits(count: max(1, Int(count)), last: ImportedTypedHistory.chromiumDate(last))
    }

    /// History and learned picks once visits to `urls` were deleted on `profile`, and the pages known to be gone. A row
    /// of chrome://history is a page on one day, so its visits of other days can be left: `left` has the pages with some.
    /// Such a page stays, with Chromium's count and last visit when `profile` is the only one that visited it; Cra keeps
    /// one count for all of a page's profiles, so another's visits aren't taken from it. `left` nil: Chromium's History
    /// couldn't be read. The user asked for the deletion, so every page is forgotten then, rather than still offered, and
    /// a next visit brings one back; but none is known to be gone, so no archived tab goes with it.
    public static func forgetting(_ urls: Set<String>, left: [String: Visits]?, profile: UUID?, history: [String: HistoryEntry],
                                  ranking: RankingData) -> (history: [String: HistoryEntry], ranking: RankingData, gone: Set<String>) {
        let gone = urls.filter { left?[$0] == nil }
        var (h, r) = SuggestionDeletion.deleting(gone, profile: profile, history: history, ranking: ranking)
        for (url, visits) in left ?? [:] where urls.contains(url) {
            guard var e = h[url], e.profiles == [CommandBarProfileScope.key(profile)] else { continue }
            e.visitCount = min(e.visitCount, visits.count)
            e.lastVisit = min(e.lastVisit, visits.last)
            h[url] = e
        }
        return (h, r, left == nil ? [] : gone)
    }
}
