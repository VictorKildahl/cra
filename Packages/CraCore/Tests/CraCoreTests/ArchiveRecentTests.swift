import CraCore
import Foundation
import Testing

struct ArchiveRecentTests {
    private func entry(_ n: Int) -> ArchivedItem {
        ArchivedItem(archivedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(n)), reason: .manual, sourceSpaceID: nil, wasPinned: false,
                     item: .tab("https://example.com/\(n)", title: "Page \(n)", parent: nil))
    }

    @Test func recentEntriesGoInFrontOfTheArchiveTheyBelongTo() {
        let whole = [entry(2), entry(1)], recent = ArchiveRecent(base: "a", entries: [entry(4), entry(3)])
        let joined = ArchiveRecent.joined(recent, whole: whole, wholeChecksum: "a", wholeUnreadable: false)
        #expect(joined.archive == recent.entries + whole)
        #expect(joined.recentCount == 2)
        #expect(ArchiveRecent.joined(nil, whole: whole, wholeChecksum: "a", wholeUnreadable: false).archive == whole)
    }

    /// archive.json was written whole after them (a tab was restored, removed, or history cleared) and Cra ended before
    /// the small file went, or an older Cra wrote it: what was taken out must not come back.
    @Test func entriesOfAnotherArchiveStayOut() {
        let whole = [entry(1)], recent = ArchiveRecent(base: "a", entries: [entry(2)])
        for checksum in ["b", nil] {
            let joined = ArchiveRecent.joined(recent, whole: whole, wholeChecksum: checksum, wholeUnreadable: false)
            #expect(joined.archive == whole && joined.recentCount == 0)
        }
    }

    /// A click on a row in Library ▸ Archived Tabs previews its page, as in Arc; a tab that never had one is restored.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320")) func anArchivedTabsPageIsPreviewed() {
        #expect(entry(1).previewURL == "https://example.com/1")
        for url in ["", "about:blank"] {
            let blank = ArchivedItem(archivedAt: Date(timeIntervalSince1970: 0), reason: .manual, sourceSpaceID: nil, wasPinned: false,
                                     item: .tab(url, title: "", parent: nil))
            #expect(blank.previewURL == nil)
        }
    }

    @Test func aDamagedArchiveKeepsTheRecentEntries() {
        let recent = ArchiveRecent(base: "a", entries: [entry(2)])
        #expect(ArchiveRecent.joined(recent, whole: [], wholeChecksum: "damaged", wholeUnreadable: true).archive == recent.entries)
    }

    @Test func theLimitHoldsForBothTogether() {
        let whole = (0..<ArchiveLimit.kept).map { _ in entry(1) }
        let newest = entry(2)
        let joined = ArchiveRecent.joined(ArchiveRecent(base: "a", entries: [newest]), whole: whole, wholeChecksum: "a", wholeUnreadable: false)
        #expect(joined.archive.count == ArchiveLimit.kept && joined.archive.first == newest)
    }

    @Test func onlyEntriesPutInFrontAvoidTheWholeFile() {
        var growth = ArchiveGrowth()
        #expect(growth.next() == nil, "nothing known: the whole archive")
        growth = growth.withOneMore()
        #expect(growth.next() == 1)
        growth = growth.withOneMore()
        #expect(growth.next() == 2, "both, until the whole file is written")
        growth = ArchiveGrowth()
        #expect(growth.withOneMore().added == nil, "one more after another change is still another change")
        #expect(growth.next() == nil)
        #expect(growth.added == 0, "the count starts over")
    }

    @Test func theSmallFileIsFoldedInWhenItGrows() {
        var growth = ArchiveGrowth(added: ArchiveRecent.foldsPast)
        #expect(growth.next() == ArchiveRecent.foldsPast)
        growth = growth.withOneMore()
        #expect(growth.next() == nil)
        #expect(growth.next() == nil, "nothing added since: the whole archive, as asked")
    }

    @Test func theFileReadsBack() throws {
        let recent = ArchiveRecent(base: "abc", entries: [entry(1)])
        #expect(try JSONDecoder().decode(ArchiveRecent.self, from: JSONEncoder().encode(recent)) == recent)
    }
}
