import CraCore
import Foundation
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

    /// Chromium keeps a bookmarked page's row, with no visits.
    @Test func aBookmarkedPageGoes() {
        let now = DeletedHistoryPages.forgetting([page], left: [page: .init(count: 0, last: .distantPast)], profile: nil,
                                                 history: [page: entry(page)], ranking: RankingData())
        #expect(now.history.isEmpty)
        #expect(now.gone == [page])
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
