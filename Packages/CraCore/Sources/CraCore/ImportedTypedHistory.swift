import Foundation

/// The addresses typed in the browser an import came from (GitHub #809). Arc's import brings a Chromium
/// browser's history, typed counts included, so its omnibox kept completing "youtube" to youtube.com after a
/// switch. Cra's import brought the tabs and none of the history: with videos open and nothing typed in Cra
/// yet, ⌘T completed to a video tab. Each imported profile's typed pages (Chromium History's `urls` rows
/// with a typed_count) now go into history.json on the Cra profile its spaces landed on, where
/// TypedCompletion reads them.
public enum ImportedTypedHistory {
    /// A row of a Chromium History's `urls` table.
    public struct Row: Equatable, Sendable {
        public var url: String
        public var title: String
        public var typedCount: Int
        public var visitCount: Int
        public var lastVisit: Date

        public init(url: String, title: String, typedCount: Int, visitCount: Int, lastVisit: Date) {
            self.url = url
            self.title = title
            self.typedCount = typedCount
            self.visitCount = visitCount
            self.lastVisit = lastVisit
        }
    }

    /// The most typed pages one profile brings: Cra's history keeps 5000 entries in all.
    public static let limit = 1000

    /// The query a Chromium History answers with the rows to bring.
    public static let query = """
        SELECT url, title, typed_count, visit_count, last_visit_time FROM urls
        WHERE hidden = 0 AND typed_count > 0 ORDER BY typed_count DESC LIMIT \(limit)
        """

    /// The same rows from a Firefox or Zen places.sqlite (#1341). Firefox keeps no typed count: a page
    /// typed into its address bar has `typed` = 1 and a visit of type 2 (TRANSITION_TYPED) each time,
    /// so the count is its typed visits, and at least 1 for a page marked typed whose visits expired.
    public static let firefoxQuery = """
        SELECT p.url AS url, p.title AS title, p.visit_count AS visit_count, p.last_visit_date AS last_visit_date,
          MAX(p.typed, IFNULL(t.n, 0)) AS typed_count
        FROM moz_places p LEFT JOIN (SELECT place_id, COUNT(*) AS n FROM moz_historyvisits WHERE visit_type = 2 GROUP BY place_id) t
          ON t.place_id = p.id
        WHERE p.hidden = 0 AND (p.typed = 1 OR t.n > 0) ORDER BY typed_count DESC LIMIT \(limit)
        """

    /// A row `firefoxQuery` answers with ([column: Int64 | String], a NULL column left out); its last
    /// visit is in Firefox's microseconds since 1970.
    public static func firefoxRow(_ r: [String: Any]) -> Row? {
        guard let url = r["url"] as? String, let typed = r["typed_count"] as? Int64 else { return nil }
        return Row(url: url, title: r["title"] as? String ?? "", typedCount: Int(typed), visitCount: Int(r["visit_count"] as? Int64 ?? 0),
                   lastVisit: Date(timeIntervalSince1970: Double(r["last_visit_date"] as? Int64 ?? 0) / 1_000_000))
    }

    /// Chromium's time: microseconds since 1 January 1601 UTC.
    public static func chromiumDate(_ microseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(microseconds) / 1_000_000 - 11_644_473_600)
    }

    /// The entries `rows` add to or change in `history`, typed and visited on `profile` (nil: Default).
    /// Only web pages count. An address Cra already has keeps the larger of its counts and its later
    /// visit, so importing the same browser twice changes nothing the second time; rows Cra counts under
    /// one address (a bare host and its "/") add up.
    public static func merging(_ rows: [Row], into history: [String: HistoryEntry], profile: UUID?) -> [HistoryEntry] {
        var imported: [String: Row] = [:]
        var order: [String] = []
        for r in rows.sorted(by: { $0.typedCount > $1.typedCount }).prefix(limit) where r.typedCount > 0 {
            guard let scheme = URLComponents(string: r.url)?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { continue }
            let key = TypedCompletion.key(r.url)
            if var known = imported[key] {
                known.typedCount += r.typedCount
                known.visitCount += r.visitCount
                known.lastVisit = max(known.lastVisit, r.lastVisit)
                if known.title.isEmpty { known.title = r.title }
                imported[key] = known
            } else {
                imported[key] = r
                order.append(key)
            }
        }
        var changed: [HistoryEntry] = []
        for key in order {
            guard let r = imported[key] else { continue }
            let before = history[key]
            var e = before ?? HistoryEntry(url: key, title: r.title, lastVisit: r.lastVisit, visitCount: 0)
            e.visited(in: profile)
            e.typedCount = max(e.typedCount ?? 0, r.typedCount)
            e.visitCount = max(e.visitCount, r.visitCount)
            e.lastVisit = max(e.lastVisit, r.lastVisit)
            if e.title.isEmpty { e.title = r.title }
            if e != before { changed.append(e) }
        }
        return changed
    }
}
