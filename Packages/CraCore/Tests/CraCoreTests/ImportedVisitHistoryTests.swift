import Foundation
import Testing
@testable import CraCore

/// An import brings the pages visited in the other browser, typed or not (GitHub #1761), so ⌘T's history rows know
/// them as Arc's did after its own import.
struct ImportedVisitHistoryTests {
    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    private func row(_ url: String, typed: Int = 0, visits: Int = 1, title: String = "", at date: Date? = nil) -> ImportedTypedHistory.Row {
        ImportedTypedHistory.Row(url: url, title: title, typedCount: typed, visitCount: visits, lastVisit: date ?? day)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func aPageOnlyVisitedComesOverWithoutATypedCount() {
        let rows = [row("https://news.example/story/1761", visits: 14, title: "The story")]
        let entries = ImportedVisitHistory.merging(rows, into: [:], profile: nil)
        #expect(entries.map(\.url) == ["https://news.example/story/1761"])
        #expect(entries.first?.visitCount == 14 && entries.first?.title == "The story" && entries.first?.lastVisit == day)
        #expect(entries.first?.typedCount == nil, "typed completion stays with what was typed (#809)")
        #expect(entries.first?.profiles == ["default"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func typedCompletionStillLeadsOnlyToTypedAddresses() {
        // A video watched 40 times, never typed, and the homepage typed twice: ⌘T still completes "youtube" to the homepage.
        let typed = ImportedTypedHistory.merging([row("https://www.youtube.com/", typed: 2, visits: 3)], into: [:], profile: nil)
        var history = Dictionary(typed.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        for e in ImportedVisitHistory.merging([row("https://www.youtube.com/watch?v=v1761", visits: 40), row("https://www.youtube.com/", visits: 3)],
                                              into: history, profile: nil) {
            history[e.url] = e
        }
        #expect(history["https://www.youtube.com/"]?.typedCount == 2, "the visits keep the typed count")
        let pages = history.values.compactMap { e in e.typedCount.flatMap { TypedCompletion.Page(url: e.url, typedCount: $0) } }
        #expect(TypedCompletion.lead(for: "youtube", pages: pages)?.completion == "youtube.com")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func onlyWebPagesAndTheLastVisitedComeOver() {
        var rows = [row("chrome://settings/", visits: 9), row("file:///Users/x/a.html", visits: 9), row("https://never.example/", visits: 0)]
        rows += (0..<(ImportedVisitHistory.limit + 10)).map { i in
            row("https://site.example/\(i)", visits: 1, at: day.addingTimeInterval(Double(i)))
        }
        let entries = ImportedVisitHistory.merging(rows, into: [:], profile: nil)
        #expect(entries.count == ImportedVisitHistory.limit)
        #expect(!entries.contains { $0.url.hasPrefix("chrome:") || $0.url.hasPrefix("file:") || $0.url == "https://never.example/" })
        #expect(!entries.contains { $0.url == "https://site.example/0" }, "the oldest visits stay behind")
        #expect(entries.first?.url == "https://site.example/\(ImportedVisitHistory.limit + 9)", "the last visited first")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func importingTwiceChangesNothingAndCraKeepsItsOwnCounts() {
        let rows = [row("https://news.example/", visits: 4, title: "News")]
        let first = ImportedVisitHistory.merging(rows, into: [:], profile: nil)
        let history = Dictionary(first.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(ImportedVisitHistory.merging(rows, into: history, profile: nil).isEmpty)
        var mine = HistoryEntry(url: "https://news.example/", title: "Mine", lastVisit: day.addingTimeInterval(60), visitCount: 9)
        mine.profiles = ["default"]
        #expect(ImportedVisitHistory.merging(rows, into: [mine.url: mine], profile: nil).isEmpty,
                "visited more and later in Cra: the import changes nothing")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1761"))
    func aBareHostAndItsSlashAddUp() {
        let rows = [row("https://example.com", visits: 2, at: day), row("https://example.com/", visits: 3, title: "Bare", at: day.addingTimeInterval(60))]
        let entries = ImportedVisitHistory.merging(rows, into: [:], profile: nil)
        #expect(entries.count == 1 && entries[0].url == "https://example.com/" && entries[0].visitCount == 5)
        #expect(entries[0].lastVisit == day.addingTimeInterval(60) && entries[0].title == "Bare")
    }
}
