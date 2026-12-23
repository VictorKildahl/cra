import CraCore
import Foundation
import Testing

/// Downloads show their progress and failures in the downloads list, as in Arc (#85 follow-up).
struct DownloadRowTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Arc 1.174.3's line while a download runs: both sizes in the total's unit and the time left, "4,7/24,0 MB · 12s"
    /// (a 24 MB file at 2 MB/s, read every 1.2 s: 12, 11, 9, 6, 5, 4, 2, 1 s left). Cra wrote the speed (#898).
    @Test(.bug("https://github.com/crabrowser/cra/issues/898"))
    func runningShowsProgressAndTimeLeft() {
        #expect(DownloadRow.subtitle(.downloading(received: 4_700_000, total: 24_000_000, bytesPerSecond: 1_600_000), now: now) == "4.7/24.0 MB · 13s")
        #expect(DownloadRow.subtitle(.downloading(received: 66_000, total: 10_000_000, bytesPerSecond: nil), now: now) == "0.1/10.0 MB")
        #expect(DownloadRow.subtitle(.downloading(received: 3_000_000, total: -1, bytesPerSecond: nil), now: now) == "3 MB")
        #expect(DownloadRow.subtitle(.downloading(received: 500, total: 900, bytesPerSecond: 100), now: now) == "500/900 bytes · 4s")
        #expect(DownloadRow.subtitle(.downloading(received: 1_000_000, total: 1_540_000_000, bytesPerSecond: 10_000_000), now: now) == "0.0/1.5 GB · 2m 34s")
    }

    /// The time left never reads 0 while bytes are still to come, and the speed is steadied between samples.
    @Test(.bug("https://github.com/crabrowser/cra/issues/898"))
    func timeLeftCountsDownSteadily() {
        #expect(DownloadRow.remaining(0.2) == "1s")
        #expect(DownloadRow.remaining(60) == "1m")
        #expect(DownloadRow.remaining(3_725) == "1h 2m")
        #expect(DownloadRow.smoothed(nil, 2_000_000) == 2_000_000)
        // One slow sample moves a steady 2 MB/s only part of the way.
        #expect(DownloadRow.smoothed(2_000_000, 500_000) == 1_550_000)
    }

    @Test func trayTicksOnlyWhileShowingAnAge() {
        var live = DownloadList.Live(id: 1, name: "a", path: "", started: now, received: 500, total: 900, percent: 55, updated: now)
        live.bytesPerSecond = 100
        var rows: [DownloadList.Listed] = [.live(live)]
        live.paused = true
        rows.append(.live(live))
        live.paused = false
        live.failed = true
        rows.append(.live(live))
        live.failed = false
        live.cancelled = true
        rows.append(.live(live))
        #expect(!rows.contains { $0.trayShowsAge })

        rows[0] = .finished(.init(id: UUID(), path: "/a", date: now))
        #expect(rows.contains { $0.trayShowsAge })

        rows.removeFirst()
        #expect(!rows.contains { $0.trayShowsAge })
    }

    @Test func failedAndCancelled() {
        #expect(DownloadRow.subtitle(.failed, now: now) == "Failed to Download")
        #expect(DownloadRow.subtitle(.cancelled, now: now) == "Cancelled")
    }

    /// It said "3 minutes ago" in every language.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func finishedShowsItsAgeInCrasLanguage() {
        let row = DownloadRow.State.finished(at: now.addingTimeInterval(-180))
        let said = { (language: String) in
            L10n.using(L10nCatalog(language: language, strings: [:])) { DownloadRow.subtitle(row, now: now) }
        }
        #expect(said("zh-Hans").contains("分钟前"))
        #expect(said("zh-Hant").contains("分鐘前"))
        #expect(said("tr").contains("dakika önce"))
        #expect(said("en") == "3 minutes ago")
    }

    @Test func finishedShowsItsAge() {
        #expect(DownloadRow.subtitle(.finished(at: now.addingTimeInterval(-54)), now: now) == "54 seconds ago")
        // Just finished, or a clock that ran backwards: never "in 0 seconds".
        #expect(DownloadRow.subtitle(.finished(at: now), now: now) == "1 second ago")
        #expect(DownloadRow.subtitle(.finished(at: now.addingTimeInterval(2)), now: now) == "1 second ago")
    }

    @Test(arguments: [(Int64(980), "980 bytes"), (12_400, "12 KB"), (3_000_000, "3 MB"), (1_540_000_000, "1.5 GB"), (999_960, "1 MB")])
    func sizesInEnglish(n: Int64, text: String) {
        #expect(DownloadRow.bytes(n) == text)
    }

    @Test func speedNeedsASpanAndGrowth() {
        #expect(DownloadRow.speed(fromBytes: 0, at: now, toBytes: 1_000, at: now.addingTimeInterval(0.1)) == nil)
        #expect(DownloadRow.speed(fromBytes: 1_000, at: now, toBytes: 500, at: now.addingTimeInterval(1)) == nil)
        #expect(DownloadRow.speed(fromBytes: 0, at: now, toBytes: 2_000, at: now.addingTimeInterval(2)) == 1_000)
    }

    /// 0.1.60 crashed in the downloads list: a stalled download's speed is steadied toward 0 with each report
    /// and never reaches it, so its time left grew past any whole number of seconds, and turning it into one
    /// trapped. A time that long is no estimate: the line shows the sizes alone, as it does with no speed.
    @Test(.bug(id: "crash-download-stalled-time-left"))
    func aStalledDownloadShowsNoTimeLeft() {
        var speed: Double? = 2_000_000
        for _ in 0..<400 { speed = DownloadRow.smoothed(speed, 0) }
        #expect(speed! > 0)
        #expect(DownloadRow.subtitle(.downloading(received: 3_000_000, total: 1_000_000_000, bytesPerSecond: speed), now: now) == "0.0/1.0 GB")
        #expect(DownloadRow.subtitle(.downloading(received: 3_000_000, total: 1_000_000_000, bytesPerSecond: .leastNonzeroMagnitude), now: now) == "0.0/1.0 GB")
        #expect(DownloadRow.subtitle(.downloading(received: 3_000_000, total: 1_000_000_000, bytesPerSecond: .nan), now: now) == "0.0/1.0 GB")
        // A slow but real download still shows its time, however long.
        #expect(DownloadRow.subtitle(.downloading(received: 0, total: 50_000_000_000, bytesPerSecond: 100_000), now: now) == "0.0/50.0 GB · 138h 53m")
    }

    /// The time left itself never traps, whatever it is given.
    @Test(.bug(id: "crash-download-stalled-time-left"))
    func timeLeftTakesAnyNumber() {
        for seconds in [Double.infinity, -.infinity, .nan, 1e300, Double(Int.max), -5] { _ = DownloadRow.remaining(seconds) }
        #expect(DownloadRow.remaining(-5) == "1s")
    }

    /// Library ▸ Downloads names a finished file by its kind and the site it came from, as Arc's Library does
    /// ("Movie from pixabay.com" for a file served from cdn.pixabay.com), not by its age, which read
    /// "in 0 seconds" as it finished (#898).
    @Test(.bug("https://github.com/crabrowser/cra/issues/898"))
    func libraryNamesTheKindAndTheSite() {
        #expect(DownloadRow.libraryDetail(kind: .movie, whereFroms: ["https://cdn.pixabay.com/video/2026/384550_medium.mp4",
                                                                     "https://pixabay.com/videos/"]) == "Movie from pixabay.com")
        #expect(DownloadRow.libraryDetail(kind: .diskImage, whereFroms: ["https://superlogical.com/rex/Rex.dmg"]) == "Disk Image from superlogical.com")
        #expect(DownloadRow.libraryDetail(kind: .zip, whereFroms: ["https://files.example.co.uk/a.zip"]) == "Zip Archive from example.co.uk")
    }

    /// A file of no kind Arc names is a "Download"; with no site in its addresses (no WhereFroms, a private
    /// window, a local address) the kind stands alone, as Arc 1.174.3 showed for files from *.localhost.
    @Test(.bug("https://github.com/crabrowser/cra/issues/898"))
    func libraryWithoutAKindOrASite() {
        #expect(DownloadRow.libraryDetail(kind: nil, whereFroms: ["https://example.com/notes.txt"]) == "Download from example.com")
        #expect(DownloadRow.libraryDetail(kind: .image, whereFroms: []) == "Image")
        #expect(DownloadRow.libraryDetail(kind: .zip, whereFroms: ["http://cdn.q.localhost:18898/f/a.zip", "http://www.p.localhost:18898/"]) == "Zip Archive")
        #expect(DownloadRow.libraryDetail(kind: nil, whereFroms: ["http://192.168.1.4/a.bin"]) == "Download")
        // The page's site stands in when the download's own address names none.
        #expect(DownloadRow.libraryDetail(kind: .pdf, whereFroms: ["blob:https://x", "https://www.docs.example.com/"]) == "PDF from example.com")
    }
}

@Suite struct DownloadRowCancelledSiteTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func aCancelledRowNamesItsSiteAsArcs() {
        let now = Date()
        #expect(DownloadRow.subtitle(.cancelled, now: now, host: "httpcan.org") == "Cancelled · from httpcan.org")
        #expect(DownloadRow.subtitle(.cancelled, now: now, host: "dl.cdn.example.co.uk") == "Cancelled · from example.co.uk")
        // An address, localhost or no host names no site.
        #expect(DownloadRow.subtitle(.cancelled, now: now, host: "127.0.0.1") == "Cancelled")
        #expect(DownloadRow.subtitle(.cancelled, now: now, host: "localhost") == "Cancelled")
        #expect(DownloadRow.subtitle(.cancelled, now: now) == "Cancelled")
        // Only a cancelled one: a failed one keeps Arc's failure text.
        #expect(DownloadRow.subtitle(.failed, now: now, host: "httpcan.org") == "Failed to Download")
    }
}
