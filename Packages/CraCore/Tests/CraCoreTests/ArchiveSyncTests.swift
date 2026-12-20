import CraCore
import Foundation
import Testing

/// GitHub #2166: with Sync through CloudKit, the Archive travels between Macs, so a tab archived on one is in the other's
/// Library and a tab sync takes out of the sidebar is still in an Archive.
struct ArchiveSyncTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ url: String, hoursAgo: Double, id: UUID = UUID()) -> ArchivedItem {
        var item = SidebarItem.tab(url, title: url, parent: nil)
        item.id = id
        return ArchivedItem(archivedAt: now.addingTimeInterval(-hoursAgo * 3600), reason: .manual, sourceSpaceID: nil,
                            wasPinned: false, item: item)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2166"))
    func aTabArchivedOnOneMacIsInTheOthersArchive() throws {
        let a = entry("https://a.example", hoursAgo: 1), b = entry("https://b.example", hoursAgo: 2)
        let old = entry("https://old.example", hoursAgo: 24 * 40)
        // Mac A's payload: its last 30 days, newest first; the 40-day-old entry stays home.
        let payload = ArchiveSync.payload(archive: [a, old], gone: [:], now: now)
        #expect(payload.entries.map(\.id) == [a.id])
        // Mac B, which has b, merges it: both, newest first.
        let merged = ArchiveSync.merge(local: [b], gone: [:], remote: payload, inSidebar: [], now: now)
        #expect(merged.archive.map(\.id) == [a.id, b.id])
        #expect(merged.added == 1 && merged.removed == 0)
        // The bytes are the same for the same archive, so a Mac whose archive didn't change sends nothing again.
        #expect(ArchiveSync.encode(payload) == ArchiveSync.encode(ArchiveSync.payload(archive: [a, old], gone: [:], now: now)))
        let decoded = try #require(ArchiveSync.decode(ArchiveSync.encode(payload)))
        #expect(decoded == payload)
        // Merging the same payload again changes nothing.
        let again = ArchiveSync.merge(local: merged.archive, gone: merged.gone, remote: payload, inSidebar: [], now: now)
        #expect(again.archive == merged.archive && again.added == 0 && again.removed == 0)
    }

    /// An entry restored or removed on one Mac leaves the other's Archive, and isn't brought back by it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2166"))
    func aRestoreOrRemoveOnOneMacTakesTheEntryOutOfTheOthers() {
        let a = entry("https://a.example", hoursAgo: 5), b = entry("https://b.example", hoursAgo: 6)
        // Mac A restored a an hour ago.
        let gone = ArchiveSync.gone(before: [a, b], after: [b], known: [:], now: now)
        #expect(gone[a.id] == now)
        let payload = ArchiveSync.payload(archive: [b], gone: gone, now: now)
        let merged = ArchiveSync.merge(local: [a, b], gone: [:], remote: payload, inSidebar: [], now: now)
        #expect(merged.archive.map(\.id) == [b.id])
        #expect(merged.removed == 1)
        // A later archive of the same tab (after the restore) is a new entry and stays.
        let later = ArchivedItem(archivedAt: now.addingTimeInterval(60), reason: .manual, sourceSpaceID: nil, wasPinned: false, item: a.item)
        let back = ArchiveSync.merge(local: [later, b], gone: [:], remote: payload, inSidebar: [], now: now.addingTimeInterval(120))
        #expect(back.archive.map(\.id) == [a.id, b.id])
        // A tab open in this Mac's sidebar isn't put in its Archive too.
        let open = ArchiveSync.merge(local: [], gone: [:], remote: ArchiveSync.payload(archive: [a], gone: [:], now: now),
                                     inSidebar: [a.id], now: now)
        #expect(open.archive.isEmpty)
        // But it goes back up with this Mac's record, or that would take it out of the other Mac's Archive.
        #expect(open.open.map(\.id) == [a.id])
        #expect(ArchiveSync.payload(archive: open.archive, gone: open.gone, open: open.open, now: now).entries.map(\.id) == [a.id])
    }

    /// The archive's own limit drops its oldest entries (ArchiveLimit): that isn't a removal the other Mac follows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2166"))
    func entriesDroppedForTheLimitStayInTheOtherMacsArchive() {
        let newest = entry("https://n.example", hoursAgo: 1), mid = entry("https://m.example", hoursAgo: 2)
        let oldest = entry("https://o.example", hoursAgo: 3)
        #expect(ArchiveSync.gone(before: [newest, mid, oldest], after: [newest, mid], known: [:], now: now).isEmpty)
        // A middle one removed is a removal.
        #expect(ArchiveSync.gone(before: [newest, mid, oldest], after: [newest, oldest], known: [:], now: now).keys.sorted() == [mid.id])
        // Removals older than the window are forgotten.
        let known = [UUID(): now.addingTimeInterval(-ArchiveSync.window - 1)]
        #expect(ArchiveSync.gone(seen: [], after: [], known: known, now: now).isEmpty)
    }
}

extension ArchiveSyncTests {
    /// What a Mac keeps between rounds tells removals made while Cra was quit, and forgets what left the window.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2166"))
    func theLastRoundsEntriesSurviveARelaunch() throws {
        let a = entry("https://a.example", hoursAgo: 1), old = entry("https://old.example", hoursAgo: 24 * 40)
        let local = ArchiveSync.Local(archive: [a, old], gone: [UUID(): now.addingTimeInterval(-ArchiveSync.window - 5)], now: now)
        #expect(local.seen.map(\.id) == [a.id])
        #expect(local.gone.isEmpty)
        let read = try JSONDecoder().decode(ArchiveSync.Local.self, from: JSONEncoder().encode(local))
        #expect(read == local)
        // a was restored while Cra was quit: the next round finds it gone.
        #expect(ArchiveSync.gone(seen: read.seen, after: [], known: read.goneByID, now: now).keys.sorted() == [a.id])
    }
}
