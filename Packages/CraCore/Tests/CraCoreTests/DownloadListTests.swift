import CraCore
import Foundation
import Testing

/// What the downloads tray and Library ▸ Downloads list.
struct DownloadListTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func entry(_ name: String, at s: TimeInterval) -> DownloadList.Entry {
        DownloadList.Entry(id: UUID(), path: "/Downloads/" + name, date: t0.addingTimeInterval(s))
    }

    func live(_ id: UInt32, _ name: String, at s: TimeInterval, failed: Bool = false) -> DownloadList.Live {
        var l = DownloadList.Live(id: id, name: name, path: "", started: t0.addingTimeInterval(s), received: 172_200_000,
                                  total: 257_100_000, percent: 66, updated: t0.addingTimeInterval(s))
        l.failed = failed
        return l
    }

    /// A download Chrome drops from its own list (an extension's chrome.downloads.erase, as Free Download Manager's
    /// does to each download it takes over) leaves both of Cra's lists, as it leaves chrome://downloads; it had stayed
    /// as "Cancelled" for the session. Another download's row and the finished files stay.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1382"))
    func downloadChromeRemovedLeavesBothLists() {
        var taken = live(3, "taken-over.zip", at: 40)
        taken.cancelled = true
        let done = entry("photo.jpg", at: 20), running = live(4, "big.dmg", at: 30)
        let before = [running, taken]
        #expect(DownloadList.tray(entries: [done], live: before, limit: 5) { _ in true }.map(\.name) == ["photo.jpg", "big.dmg", "taken-over.zip"])
        let after = DownloadList.removedByChrome(3, from: before)
        #expect(DownloadList.tray(entries: [done], live: after, limit: 5) { _ in true }.map(\.name) == ["photo.jpg", "big.dmg"])
        #expect(DownloadList.library(entries: [done], live: after, query: "") { _ in true }.map(\.name) == ["big.dmg", "photo.jpg"])
        #expect(DownloadList.removedByChrome(9, from: before) == before)
    }

    /// A download still running shows on Library ▸ Downloads, not only in the tray, with the ones
    /// that failed this session; newest first, next to the finished files still on disk.
    @Test(.bug("https://github.com/crabrowser/cra/issues/245"))
    func libraryListsRunningDownloads() {
        let old = entry("report.pdf", at: 0), gone = entry("deleted.zip", at: 10), done = entry("photo.jpg", at: 20)
        let rows = DownloadList.library(entries: [old, gone, done], live: [live(7, "big.dmg", at: 30), live(8, "broken.iso", at: 5, failed: true)],
                                        query: "", fileExists: { $0 != gone.path })
        #expect(rows.map(\.name) == ["big.dmg", "photo.jpg", "broken.iso", "report.pdf"])
        #expect(rows.first == .live(live(7, "big.dmg", at: 30)))
    }

    @Test func librarySearchMatchesRunningAndFinishedNames() {
        let rows = DownloadList.library(entries: [entry("Invoice-March.pdf", at: 0), entry("cat.png", at: 1)],
                                        live: [live(1, "invoice-april.pdf", at: 2)], query: " INVOICE ", fileExists: { _ in true })
        #expect(rows.map(\.name) == ["invoice-april.pdf", "Invoice-March.pdf"])
    }

    @Test func addressButtonFollowsUnfilteredDownloadsAcrossSessions() {
        let saved = entry("saved.pdf", at: 0), gone = entry("gone.pdf", at: 1)
        var replacement = entry("saved.pdf", at: 2)
        replacement.incognito = true
        var paused = live(1, "paused.zip", at: 3)
        paused.incognito = true
        paused.paused = true
        let failed = live(2, "failed.zip", at: 4, failed: true)
        let exists = { (path: String) in path != gone.path }
        for entries in [[], [gone], [saved, gone], [saved, replacement]] {
            for rows in [[], [paused], [failed], [paused, failed]] {
                for incognito in [false, true] {
                    let presence = DownloadList.LibraryPresence(entries: entries, live: rows, incognito: incognito)
                    let list = DownloadList.library(entries: entries, live: rows, query: "", incognito: incognito, fileExists: exists)
                    #expect(presence.hasRows(fileExists: exists) == !list.isEmpty)
                }
            }
        }
    }

    @Test func addressButtonStopsAtTheFirstAvailableDownload() {
        let files = [entry("old.pdf", at: 0), entry("new.pdf", at: 1)]
        var checks = [String]()
        let exists = { (path: String) in checks.append(path); return true }
        var running = live(1, "running.zip", at: 2)
        let before = DownloadList.LibraryPresence(entries: files, live: [running], incognito: false)
        running.received += 1
        #expect(before == DownloadList.LibraryPresence(entries: files, live: [running], incognito: false))
        #expect(before.hasRows(fileExists: exists))
        #expect(checks.isEmpty)
        let saved = DownloadList.LibraryPresence(entries: files, live: [], incognito: false)
        running.incognito = true
        #expect(saved == DownloadList.LibraryPresence(entries: files, live: [running], incognito: false))
        #expect(saved.hasRows(fileExists: exists))
        #expect(checks == [files[1].path])
    }

    /// The tray keeps the newest few, oldest at the top, live rows included (Arc's tray).
    @Test func trayKeepsTheNewestOldestFirst() {
        let rows = DownloadList.tray(entries: [entry("a", at: 0), entry("b", at: 1), entry("c", at: 3)], live: [live(1, "d", at: 2)],
                                     limit: 3, fileExists: { $0 != "/Downloads/c" })
        #expect(rows.map(\.name) == ["a", "b", "d"])
    }

    /// A download that stopped receiving doesn't keep the bin over the sidebar's buttons: two sat
    /// at "0 bytes" with no file name, and the bin stayed for good. Chromium reporting it again,
    /// unchanged, doesn't count as moving.
    @Test(.bug("https://github.com/crabrowser/cra/issues/491"))
    func stuckDownloadDoesNotHoldTheBin() {
        var stuck = live(1, "", at: 0)
        stuck.received = 0
        #expect(DownloadList.holdsBin([stuck], now: t0.addingTimeInterval(29)))
        stuck.updated = t0.addingTimeInterval(3599)
        #expect(!DownloadList.holdsBin([stuck], now: t0.addingTimeInterval(30)))
        #expect(!DownloadList.holdsBin([stuck], now: t0.addingTimeInterval(3600)))
        // One still receiving holds it, next to the stuck one.
        #expect(DownloadList.holdsBin([stuck, live(2, "big.dmg", at: 3590)], now: t0.addingTimeInterval(3600)))
    }

    /// A paused download hears nothing until it resumes, and still holds the bin (#272); one that
    /// ended doesn't.
    @Test func pausedHoldsTheBinEndedDoesNot() {
        var paused = live(1, "big.dmg", at: 0)
        paused.paused = true
        #expect(DownloadList.holdsBin([paused], now: t0.addingTimeInterval(3600)))
        #expect(!DownloadList.holdsBin([live(2, "broken.iso", at: 0, failed: true)], now: t0))
        #expect(!DownloadList.holdsBin([], now: t0))
    }

    /// Chromium went quiet about a running download (no bytes for a while: a slow server, several
    /// downloads sharing one, Safe Browsing's check at the end). With Safe Browsing on, the engine writes
    /// it to "Unconfirmed <n>.crdownload", so neither the file nor <file>.crdownload is there yet: that
    /// read as Cancelled while Finder showed it downloading (#895). The engine reports a real cancel itself.
    @Test(.bug("https://github.com/crabrowser/cra/issues/895"))
    func quietDownloadWithoutItsFileIsNotCancelledOnTheEngine() {
        #expect(DownloadList.quietEnding(total: 257_100_000, partialBesideIt: false, size: nil) == nil)
        #expect(DownloadList.quietEnding(total: -1, partialBesideIt: false, size: nil) == nil)
        // The file there at its full size, nothing partial beside it: it finished while Chromium was quiet.
        #expect(DownloadList.quietEnding(total: 257_100_000, partialBesideIt: false, size: 257_100_000) == .complete)
        #expect(DownloadList.quietEnding(total: 257_100_000, partialBesideIt: true, size: 257_100_000) == nil)
        #expect(DownloadList.quietEnding(total: 257_100_000, partialBesideIt: false, size: 1_000) == nil)
    }

    /// A file deleted and then downloaded again under the same name is one row, the new one, in Library ▸
    /// Downloads and the tray: its old entry came back beside it, which looked like hidden downloads
    /// reappearing (#898). The history keeps both entries (Tidy Downloads may still move the older file).
    @Test(.bug("https://github.com/crabrowser/cra/issues/898"))
    func aFileDownloadedAgainToTheSamePathIsOneRow() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let old = DownloadList.Entry(id: UUID(), path: "/D/384550_medium.mp4", date: t)
        let other = DownloadList.Entry(id: UUID(), path: "/D/rex.dmg", date: t.addingTimeInterval(10))
        let again = DownloadList.Entry(id: UUID(), path: "/D/384550_medium.mp4", date: t.addingTimeInterval(300))
        let entries = [old, other, again]
        #expect(DownloadList.newestPerPath(entries).map(\.id) == [other.id, again.id])
        let rows = DownloadList.library(entries: entries, live: [], query: "", fileExists: { _ in true })
        #expect(rows.map(\.id) == [again.id.uuidString, other.id.uuidString])
        let tray = DownloadList.tray(entries: entries, live: [], limit: 5, fileExists: { _ in true })
        #expect(tray.map(\.id) == [other.id.uuidString, again.id.uuidString])
    }

    /// What is downloaded in an incognito window stays there: a normal window's tray and Library ▸ Downloads
    /// don't list it, running or finished, and an incognito window lists only those (Chrome's incognito
    /// downloads page). Cra listed every download in every window (#899).
    @Test(.bug("https://github.com/crabrowser/cra/issues/899"))
    func incognitoDownloadsStayInIncognitoWindows() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let normal = DownloadList.Entry(id: UUID(), path: "/D/report.pdf", date: t)
        let secret = DownloadList.Entry(id: UUID(), path: "/D/secret.pdf", date: t.addingTimeInterval(5), incognito: true)
        var running = DownloadList.Live(id: 7, name: "big.dmg", path: "", started: t.addingTimeInterval(9), received: 1, total: 10,
                                        percent: 10, updated: t.addingTimeInterval(9))
        running.incognito = true
        let all: (String) -> Bool = { _ in true }
        #expect(DownloadList.library(entries: [normal, secret], live: [running], query: "", fileExists: all).map(\.name) == ["report.pdf"])
        #expect(DownloadList.tray(entries: [normal, secret], live: [running], limit: 5, fileExists: all).map(\.name) == ["report.pdf"])
        #expect(DownloadList.library(entries: [normal, secret], live: [running], query: "", incognito: true, fileExists: all).map(\.name)
                == ["big.dmg", "secret.pdf"])
        // Screenshots the system took belong to the normal windows.
        let shot = DownloadList.Entry(id: UUID(), path: "/D/Screenshot.png", date: t)
        #expect(DownloadList.tray(entries: [secret], live: [], screenshots: [shot], limit: 5, incognito: true, fileExists: all).map(\.name)
                == ["secret.pdf"])
    }

    /// An incognito download is never written to downloads.json, so it is gone after a relaunch (#899).
    @Test(.bug("https://github.com/crabrowser/cra/issues/899"))
    func incognitoDownloadsAreNeverSaved() throws {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let normal = DownloadList.Entry(id: UUID(), path: "/D/report.pdf", date: t)
        let secret = DownloadList.Entry(id: UUID(), path: "/D/secret.pdf", date: t, incognito: true)
        #expect(DownloadList.saved([normal, secret]) == [normal])
        // The flag itself never reaches the file; an older Cra reads what this one writes.
        let json = String(decoding: try JSONEncoder().encode(normal), as: UTF8.self)
        #expect(!json.contains("incognito"))
    }
}
