import CraCore
import Foundation
import Testing

/// Downloads show their progress and failures in the downloads list, as in Arc (#85 follow-up).
struct DownloadRowTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func runningShowsProgressAndSpeed() {
        let s = DownloadRow.subtitle(.downloading(received: 3_000_000, total: 10_000_000, bytesPerSecond: 1_500_000), now: now)
        #expect(s == "3 MB of 10 MB — 1.5 MB/s")
        #expect(DownloadRow.subtitle(.downloading(received: 3_000_000, total: -1, bytesPerSecond: nil), now: now) == "3 MB")
    }

    @Test func failedAndCancelled() {
        #expect(DownloadRow.subtitle(.failed, now: now) == "Failed to Download")
        #expect(DownloadRow.subtitle(.cancelled, now: now) == "Cancelled")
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

    /// Library ▸ Downloads names a finished file by its kind and the site it came from, as Arc's Library does
    /// ("Movie from pixabay.com" for a file served from cdn.pixabay.com), not by its age, which read
    /// "in 0 seconds" as it finished (#898).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/898"))
    func libraryNamesTheKindAndTheSite() {
        #expect(DownloadRow.libraryDetail(kind: .movie, whereFroms: ["https://cdn.pixabay.com/video/2026/384550_medium.mp4",
                                                                     "https://pixabay.com/videos/"]) == "Movie from pixabay.com")
        #expect(DownloadRow.libraryDetail(kind: .diskImage, whereFroms: ["https://superlogical.com/rex/Rex.dmg"]) == "Disk Image from superlogical.com")
        #expect(DownloadRow.libraryDetail(kind: .zip, whereFroms: ["https://files.example.co.uk/a.zip"]) == "Zip Archive from example.co.uk")
    }

    /// A file of no kind Arc names is a "Download"; with no site in its addresses (no WhereFroms, a private
    /// window, a local address) the kind stands alone, as Arc 1.174.3 showed for files from *.localhost.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/898"))
    func libraryWithoutAKindOrASite() {
        #expect(DownloadRow.libraryDetail(kind: nil, whereFroms: ["https://example.com/notes.txt"]) == "Download from example.com")
        #expect(DownloadRow.libraryDetail(kind: .image, whereFroms: []) == "Image")
        #expect(DownloadRow.libraryDetail(kind: .zip, whereFroms: ["http://cdn.q.localhost:18898/f/a.zip", "http://www.p.localhost:18898/"]) == "Zip Archive")
        #expect(DownloadRow.libraryDetail(kind: nil, whereFroms: ["http://192.168.1.4/a.bin"]) == "Download")
        // The page's site stands in when the download's own address names none.
        #expect(DownloadRow.libraryDetail(kind: .pdf, whereFroms: ["blob:https://x", "https://www.docs.example.com/"]) == "PDF from example.com")
    }
}
