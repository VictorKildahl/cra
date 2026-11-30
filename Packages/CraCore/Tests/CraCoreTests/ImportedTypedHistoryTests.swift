import Foundation
import Testing
@testable import CraCore

/// An import brings the addresses typed in the other browser (GitHub #809), so ⌘T completes a site's name
/// to its homepage as Arc did after its own import, not to one of the site's open tabs.
struct ImportedTypedHistoryTests {
    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    private func row(_ url: String, typed: Int, visits: Int = 1, title: String = "", at date: Date? = nil) -> ImportedTypedHistory.Row {
        ImportedTypedHistory.Row(url: url, title: title, typedCount: typed, visitCount: visits, lastVisit: date ?? day)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func theHomepageTypedInDiaLeadsAfterTheImport() {
        // barad1tos's repro: three video tabs open, the homepage typed 12 times in Dia, nothing typed in Cra.
        let rows = [row("https://www.youtube.com/", typed: 12, visits: 40, title: "YouTube"),
                    row("https://www.youtube.com/watch?v=alpha809", typed: 1)]
        let entries = ImportedTypedHistory.merging(rows, into: [:], profile: nil)
        #expect(entries.map(\.url) == ["https://www.youtube.com/", "https://www.youtube.com/watch?v=alpha809"])
        #expect(entries.first?.typedCount == 12 && entries.first?.visitCount == 40 && entries.first?.title == "YouTube")
        let pages = entries.compactMap { e in e.typedCount.flatMap { TypedCompletion.Page(url: e.url, typedCount: $0) } }
        #expect(TypedCompletion.lead(for: "youtube", pages: pages)?.completion == "youtube.com")
        #expect(TypedCompletion.lead(for: "youtube", pages: []) == nil, "without the import nothing typed leads")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func theEntriesAreOnTheProfileTheSpacesLandedOn() {
        let work = UUID()
        let entry = ImportedTypedHistory.merging([row("https://example.com/", typed: 3)], into: [:], profile: work).first
        #expect(entry?.profiles == [work.uuidString])
        #expect(entry.map { CommandBarProfileScope.suggests($0, on: work) } == true)
        #expect(entry.map { CommandBarProfileScope.suggests($0, on: nil) } == false, "Default's bar doesn't suggest Work's typing")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func importingTwiceChangesNothingAndCraKeepsItsOwnCounts() {
        var history: [String: HistoryEntry] = [:]
        let rows = [row("https://example.com/", typed: 5, visits: 9, title: "Example", at: day)]
        for e in ImportedTypedHistory.merging(rows, into: history, profile: nil) { history[e.url] = e }
        #expect(ImportedTypedHistory.merging(rows, into: history, profile: nil).isEmpty, "a second import of the same browser")

        var mine = HistoryEntry(url: "https://example.com/", title: "Mine", lastVisit: day.addingTimeInterval(86_400), visitCount: 30)
        mine.typedCount = 8
        mine.visited(in: nil)
        let merged = ImportedTypedHistory.merging(rows, into: [mine.url: mine], profile: nil)
        #expect(merged.isEmpty, "typed more, visited more and later in Cra: the import changes nothing")

        let work = UUID()
        let other = ImportedTypedHistory.merging(rows, into: [mine.url: mine], profile: work).first
        #expect(other?.profiles == ["default", work.uuidString] && other?.typedCount == 8 && other?.title == "Mine",
                "on another profile the entry gains that profile and keeps Cra's counts")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func onlyTypedWebPagesComeOver() {
        let rows = [row("https://example.com/a", typed: 0, visits: 50), row("chrome://settings/", typed: 4),
                    row("file:///Users/me/notes.html", typed: 2), row("http://example.org/", typed: 1)]
        #expect(ImportedTypedHistory.merging(rows, into: [:], profile: nil).map(\.url) == ["http://example.org/"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func aBareHostAndItsSlashAddUp() {
        let rows = [row("https://example.com", typed: 2, title: "Bare"), row("https://example.com/", typed: 3, at: day.addingTimeInterval(60))]
        let entries = ImportedTypedHistory.merging(rows, into: [:], profile: nil)
        #expect(entries.count == 1 && entries[0].url == "https://example.com/" && entries[0].typedCount == 5)
        #expect(entries[0].lastVisit == day.addingTimeInterval(60) && entries[0].title == "Bare")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func atMostTheLimitAndTheMostTypedFirst() {
        let rows = (0..<(ImportedTypedHistory.limit + 5)).map { row("https://site\($0).example/", typed: $0 + 1) }
        let entries = ImportedTypedHistory.merging(rows, into: [:], profile: nil)
        #expect(entries.count == ImportedTypedHistory.limit)
        #expect(entries.first?.typedCount == ImportedTypedHistory.limit + 5 && !entries.contains { $0.typedCount == 1 })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/809"))
    func chromiumTimeIsMicrosecondsSince1601() {
        // 13 300 000 000 000 000 µs after 1601 is 2022-06-18 12:26:40 UTC.
        #expect(ImportedTypedHistory.chromiumDate(13_300_000_000_000_000) == Date(timeIntervalSince1970: 1_655_526_400))
    }
}
