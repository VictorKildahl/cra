import CraCore
import Foundation
import SQLite3
import Testing

/// A page deleted on chrome://history leaves Cra's own history too, so ⌘T and history_search don't have it any more.
struct DeletedHistoryPagesTests {
    let t = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let work = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    let page = "https://example.com/gift", other = "https://example.com/"

    func entry(_ url: String, visits: Int = 1, on profiles: [String]? = ["default"]) -> HistoryEntry {
        var e = HistoryEntry(url: url, title: "Page", lastVisit: t, visitCount: visits)
        e.profiles = profiles
        return e
    }

    /// Several at once: they go with the picks learned for them, and the rest stays.
    @Test func deletedPagesGoWithTheirLearnedPicks() {
        let second = "https://example.com/ring"
        let history = [page: entry(page), second: entry(second), other: entry(other)]
        let ranking = RankingData(queriesToSelected: ["gift": page, "ring": second, "ex": other], commandUsage: ["newTab": 2])
        let now = DeletedHistoryPages.forgetting([page, second], left: [:], profile: nil, history: history, ranking: ranking)
        #expect(now.history == [other: entry(other)])
        #expect(now.ranking == RankingData(queriesToSelected: ["ex": other], commandUsage: ["newTab": 2]))
        #expect(now.gone == [page, second])
    }

    /// Today's row deleted, last week's visit left: the page stays, last visited then, with its picks.
    @Test func aPageWithOtherVisitsStays() {
        let lastWeek = t.addingTimeInterval(-7 * 86400)
        let ranking = RankingData(queriesToSelected: ["gift": page])
        let now = DeletedHistoryPages.forgetting([page], left: [page: .init(count: 1, last: lastWeek)], profile: nil,
                                                 history: [page: entry(page, visits: 3)], ranking: ranking)
        #expect(now.history[page]?.visitCount == 1)
        #expect(now.history[page]?.lastVisit == lastWeek)
        #expect(now.ranking == ranking)
        #expect(now.gone.isEmpty)
    }

    /// What a Chromium History with these visits to the page has left of it; `count` is its row's visit_count.
    func left(count: Int, visits: [(time: Int64, transition: Int)]) -> DeletedHistoryPages.Visits? {
        var db: OpaquePointer?
        sqlite3_open(":memory:", &db)
        defer { sqlite3_close(db) }
        sqlite3_exec(db, """
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url LONGVARCHAR, visit_count INTEGER, last_visit_time INTEGER);
            CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER);
            INSERT INTO urls VALUES (1, 'https://example.com/it''s', \(count), \(visits.map(\.time).max() ?? 0)), (2, '\(other)', 9, 9);
            INSERT INTO visits (url, visit_time, transition) VALUES (2, 9, 0x30000001);
            \(visits.map { "INSERT INTO visits (url, visit_time, transition) VALUES (1, \($0.time), \($0.transition));" }.joined())
            """, nil, nil, nil)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, DeletedHistoryPages.query("https://example.com/it's"), -1, &stmt, nil) == SQLITE_OK else {
            Issue.record("the query is wrong")
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return DeletedHistoryPages.visits(["visit_count": sqlite3_column_int64(stmt, 0), "last_visit_time": sqlite3_column_int64(stmt, 1)])
    }

    /// Opened on Monday, reloaded on Tuesday, Monday's row deleted: Chromium counts no reload, so its count is 0, but
    /// chrome://history still lists Tuesday. The page stays in ⌘T, with its picks. Rows as Chrome 159 writes them.
    @Test func aPageOnlyReloadedSinceStays() {
        let tuesday: Int64 = 13_300_000_000_000_000
        let visits = left(count: 0, visits: [(tuesday, 0x3000_0008)])
        #expect(visits == .init(count: 1, last: ImportedTypedHistory.chromiumDate(tuesday)))
        let ranking = RankingData(queriesToSelected: ["gift": page])
        let now = DeletedHistoryPages.forgetting([page], left: visits.map { [page: $0] } ?? [:], profile: nil,
                                                 history: [page: entry(page, visits: 2)], ranking: ranking)
        #expect(now.history[page]?.visitCount == 1)
        #expect(now.ranking == ranking)
        #expect(now.gone.isEmpty)
    }

    /// Nothing is left of a bookmarked page, whose row Chromium keeps without visits, nor of one whose other visits
    /// chrome://history doesn't list, in a frame or on the way to another page: they couldn't be deleted there.
    @Test func aPageHistoryNoLongerListsGoes() {
        #expect(left(count: 0, visits: []) == nil)
        #expect(left(count: 2, visits: [(9, 0x3000_0004), (8, 0x1000_0001)]) == nil)
        #expect(left(count: 3, visits: [(9, 0x3000_0004), (7, 0x3000_0001)]) == .init(count: 3, last: ImportedTypedHistory.chromiumDate(7)))
    }

    /// Chromium's History couldn't be read: the pages are forgotten as asked, but none is known to be gone, so their
    /// archived tabs stay.
    @Test func anUnreadableHistoryForgetsButTakesNoArchivedTab() {
        let now = DeletedHistoryPages.forgetting([page], left: nil, profile: nil, history: [page: entry(page), other: entry(other)],
                                                 ranking: RankingData(queriesToSelected: ["gift": page, "ex": other]))
        #expect(now.history == [other: entry(other)])
        #expect(now.ranking == RankingData(queriesToSelected: ["ex": other]))
        #expect(now.gone.isEmpty)
    }

    /// Two profiles visited it: the one it was deleted on loses it, and the other's visits are left as they are.
    @Test func anotherProfileKeepsThePage() {
        let both = entry(page, visits: 5, on: ["default", work.uuidString])
        let gone = DeletedHistoryPages.forgetting([page], left: [:], profile: work, history: [page: both], ranking: RankingData())
        #expect(gone.history == [page: entry(page, visits: 5)])
        let earlier = DeletedHistoryPages.Visits(count: 1, last: t.addingTimeInterval(-86400))
        let stays = DeletedHistoryPages.forgetting([page], left: [page: earlier], profile: work, history: [page: both], ranking: RankingData())
        #expect(stays.history == [page: both])
    }
}
