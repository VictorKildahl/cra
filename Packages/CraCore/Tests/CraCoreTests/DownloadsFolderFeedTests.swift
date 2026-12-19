import CraCore
import Foundation
import Testing

/// What else is in the Downloads folder joins the Library button's hover list, as in Arc (#1747): which files, by
/// which date, and how they sit among Cra's own downloads. Each rule is as measured in Arc 1.177.0 (DownloadsFolderFeed).
struct DownloadsFolderFeedTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let folder = "/Users/me/Downloads"

    func file(_ name: String, minutesAgo m: Double) -> DownloadsFolderFeed.File {
        .init(path: folder + "/" + name, date: now.addingTimeInterval(-m * 60))
    }

    func entry(_ name: String, minutesAgo m: Double, incognito: Bool = false) -> DownloadList.Entry {
        .init(id: UUID(), path: folder + "/" + name, date: now.addingTimeInterval(-m * 60), incognito: incognito)
    }

    /// Any kind of file and folders show; a dotted name and Chrome's unfinished download don't, Firefox's and Safari's
    /// unfinished ones do.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func whichNamesShow() {
        for name in ["report.pdf", "notes.txt", "Photos", "archive.tar.gz", "movie.part", "page.download", "no extension"] {
            #expect(DownloadsFolderFeed.listable(name: name), "\(name) shows")
        }
        for name in [".DS_Store", ".localized", ".hidden.txt", "big.zip.crdownload", "Unconfirmed 1234.CRDOWNLOAD", ""] {
            #expect(!DownloadsFolderFeed.listable(name: name), "\(name) is left out")
        }
    }

    /// The newest by the date a file last changed, newest first, however many the folder holds; hidden ones and left-out
    /// names take no place, so they never push out one that shows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func keepsTheNewest() {
        var newest = DownloadsFolderFeed.Newest(hidden: [folder + "/hidden by me.pdf"], limit: 3)
        for f in [file("a week old.zip", minutesAgo: 7 * 24 * 60), file("old.txt", minutesAgo: 90), file("new.txt", minutesAgo: 1),
                  file("hidden by me.pdf", minutesAgo: 0.5), file(".dotted", minutesAgo: 0.2), file("x.crdownload", minutesAgo: 0.1),
                  file("middle.png", minutesAgo: 30), file("older still.mov", minutesAgo: 600)] {
            newest.add(f)
        }
        #expect(newest.files.map { ($0.path as NSString).lastPathComponent } == ["new.txt", "middle.png", "old.txt"])
        #expect(!newest.wants(folder + "/hidden by me.pdf") && newest.wants(folder + "/anything else"))
    }

    /// With no limit on age: a month-old file still shows when it is among the newest, as Cra's own downloads do.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func oldFilesStillShow() {
        var newest = DownloadsFolderFeed.Newest()
        newest.add(file("from last month.pdf", minutesAgo: 30 * 24 * 60))
        #expect(newest.files.count == 1)
    }

    /// Rows come newest last, as the list reads, each with the same id every time the folder is read again, and not a
    /// screenshot row's id for the same file.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func rowsNewestLastWithStableIDs() {
        let files = [file("new.txt", minutesAgo: 1), file("old.txt", minutesAgo: 90)]
        let rows = DownloadsFolderFeed.entries(files)
        #expect(rows.map(\.name) == ["old.txt", "new.txt"])
        #expect(rows.map(\.id) == DownloadsFolderFeed.entries(files.reversed()).map(\.id))
        #expect(rows[0].id != ScreenshotFeed.id(for: files[1].path))
    }

    /// In the hover list they take their place among the downloads by date, and the newest four of all show.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func joinTheHoverListByDate() {
        let downloads = [entry("downloaded.zip", minutesAgo: 20)]
        let folderRows = DownloadsFolderFeed.entries([file("ancient.txt", minutesAgo: 600), file("saved by Mail.pdf", minutesAgo: 30),
                                                      file("Photos", minutesAgo: 10), file("movie.part", minutesAgo: 5)])
        let rows = DownloadList.tray(entries: downloads, live: [], folder: folderRows, limit: 4) { _ in true }
        #expect(rows.map(\.name) == ["saved by Mail.pdf", "downloaded.zip", "Photos", "movie.part"])
    }

    /// A file is one row: one Cra downloaded (also in an incognito window, whose row isn't listed in a normal one), one a
    /// download running now is writing, and a screenshot saved in Downloads aren't listed again from the folder.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func aFileIsListedOnce() {
        let mine = entry("mine.zip", minutesAgo: 9)
        let secret = entry("secret.pdf", minutesAgo: 8, incognito: true)
        let shot = DownloadList.Entry(id: UUID(), path: folder + "/Screenshot.png", date: now.addingTimeInterval(-7 * 60))
        let running = DownloadList.Live(id: 7, name: "big.iso", path: folder + "/big.iso", started: now, received: 1, total: 10, percent: 10,
                                        updated: now)
        let folderRows = DownloadsFolderFeed.entries(["mine.zip", "secret.pdf", "Screenshot.png", "big.iso", "other.txt"]
            .enumerated().map { file($1, minutesAgo: Double(10 - $0)) })
        let rows = DownloadList.tray(entries: [mine, secret], live: [running], screenshots: [shot], folder: folderRows, limit: 10) { _ in true }
        #expect(rows.map(\.name) == ["mine.zip", "Screenshot.png", "other.txt", "big.iso"])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    /// An incognito window lists only its own downloads, none of the folder's (#899); and a file deleted since it was read
    /// leaves the list.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func incognitoAndDeletedFiles() {
        let folderRows = DownloadsFolderFeed.entries([file("a.txt", minutesAgo: 2), file("gone.txt", minutesAgo: 1)])
        #expect(DownloadList.tray(entries: [], live: [], folder: folderRows, limit: 4, incognito: true) { _ in true }.isEmpty)
        #expect(DownloadList.tray(entries: [], live: [], folder: folderRows, limit: 4) { !$0.hasSuffix("gone.txt") }.map(\.name) == ["a.txt"])
    }

    /// Hide from Cra on one of Cra's downloads also hides its file in Downloads, which would come back as the folder's row:
    /// for good for a normal download, only until Cra quits for an incognito one, whose path is never written down (#899).
    /// One saved elsewhere, or in a folder inside Downloads, isn't the folder's row, so only its download row goes.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func hidingADownloadHidesItsFile() {
        #expect(DownloadsFolderFeed.hiding(entry("mine.zip", minutesAgo: 1), downloadsFolder: folder) == .path)
        #expect(DownloadsFolderFeed.hiding(entry("secret.pdf", minutesAgo: 1, incognito: true), downloadsFolder: folder + "/") == .pathThisRun)
        let elsewhere = DownloadList.Entry(id: UUID(), path: "/Users/me/Desktop/mine.zip", date: now)
        let deeper = DownloadList.Entry(id: UUID(), path: folder + "/Photos/mine.zip", date: now)
        let lookalike = DownloadList.Entry(id: UUID(), path: folder + " old/mine.zip", date: now)
        for e in [elsewhere, deeper, lookalike] {
            #expect(DownloadsFolderFeed.hiding(e, downloadsFolder: folder) == .rowOnly, "\(e.path)")
        }
    }

    /// Library ▸ Downloads keeps to Cra's own downloads, as Arc's Downloads page does: it takes no folder rows at all.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1747"))
    func notOnTheDownloadsPage() {
        let downloads = [entry("downloaded.zip", minutesAgo: 20)]
        #expect(DownloadList.library(entries: downloads, live: [], query: "") { _ in true }.map(\.name) == ["downloaded.zip"])
    }
}
