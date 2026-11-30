import CraCore
import Foundation
import Testing

/// Arc's Library ▸ Media (Arc 1.172.1, offline Arc on a fake home, 7 Nov 2026): screenshots on
/// the Desktop and photos in Downloads, newest first, two to a row, no date headers.
struct MediaLibraryTests {
    static func file(_ path: String, _ minutesAgo: Double) -> MediaLibrary.File {
        .init(path: path, date: Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60))
    }

    @Test func newestFirstAndOnlyMedia() {
        let files = [Self.file("/d/Screenshot 1.png", 30), Self.file("/d/notes.txt", 1), Self.file("/dl/photo.JPG", 5),
                     Self.file("/dl/clip.mov", 60), Self.file("/d/.hidden.png", 0), Self.file("/doc/report.pdf", 2)]
        #expect(MediaLibrary.shown(files, query: "").map(\.name) == ["photo.JPG", "Screenshot 1.png", "clip.mov"])
    }

    @Test func aFolderListedTwiceShowsItsFilesOnce() {
        let shot = Self.file("/Users/me/Desktop/Screenshot.png", 3)
        #expect(MediaLibrary.shown([shot, shot], query: "").count == 1)
    }

    @Test func searchesFileNames() {
        let files = [Self.file("/d/Screenshot 1.png", 30), Self.file("/dl/photo.jpg", 5)]
        #expect(MediaLibrary.shown(files, query: " SCREEN ").map(\.name) == ["Screenshot 1.png"])
    }

    /// What a scan keeps, fed one file at a time.
    static func scanned(_ files: [MediaLibrary.File], query: String = "", hidden: Set<String> = [], limit: Int = 500) -> [MediaLibrary.File] {
        var newest = MediaLibrary.Newest(query: query, hidden: hidden, limit: limit)
        for f in files where newest.wants(f.path) { newest.add(f) }
        return newest.files
    }

    /// A Downloads folder of thousands of pictures (30 Nov 2026): a search finds one older than the newest 500 too.
    @Test func aSearchFindsAPictureOlderThanTheNewest500() {
        let many = (0..<600).map { Self.file("/dl/IMG_\($0).png", Double($0)) }
        let old = Self.file("/dl/passport scan.jpg", 10_000)
        #expect(Self.scanned(many + [old], query: "passport").map(\.name) == ["passport scan.jpg"])
    }

    /// Hiding one of the newest 500 lets the next one in.
    @Test func aHiddenFileMakesRoomForTheNext() {
        let files = (0..<4).map { Self.file("/d/\($0).png", Double($0)) }
        #expect(Self.scanned(files, hidden: ["/d/0.png"], limit: 3).map(\.name) == ["1.png", "2.png", "3.png"])
    }

    /// With no query it keeps what `shown` keeps, in its order: newest first, ties by path, each path once, media only.
    @Test func theScanKeepsWhatShownKeeps() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let files = (0..<50).map { MediaLibrary.File(path: "/d/\(($0 * 37) % 50).\($0 % 3 == 0 ? "txt" : "png")", date: date.addingTimeInterval(Double($0 % 7))) }
        let twice = files + files.prefix(10)
        #expect(Self.scanned(twice, limit: 20) == MediaLibrary.shown(twice, query: "", limit: 20))
        #expect(Self.scanned(twice, query: "1", limit: 5) == MediaLibrary.shown(twice, query: "1", limit: 5))
    }

    @Test func twoToARow() {
        let files = (0..<5).map { Self.file("/d/\($0).png", Double($0)) }
        #expect(MediaLibrary.rows(files).map(\.count) == [2, 2, 1])
    }

    @Test func keepsTheNewestWhenThereAreTooMany() {
        let files = (0..<10).map { Self.file("/d/\($0).png", Double($0)) }
        #expect(MediaLibrary.shown(files, query: "", limit: 3).map(\.name) == ["0.png", "1.png", "2.png"])
    }

    /// Arc's "Hide from Arc": the file leaves the grid and stays on disk.
    @Test func hiddenFilesLeaveTheGrid() {
        let files = [MediaLibrary.File(path: "/a/one.png", date: Date(timeIntervalSince1970: 2)),
                     MediaLibrary.File(path: "/a/two.png", date: Date(timeIntervalSince1970: 1))]
        #expect(MediaLibrary.shown(files, query: "", hidden: ["/a/one.png"]).map(\.name) == ["two.png"])
    }

    /// Arc's menu on a media pick, in its order and groups.
    @Test func arcsMenu() {
        #expect(MediaLibrary.Action.allCases.map { $0.title(isVideo: false) }
                == ["Copy Image", "Send via iMessage", "AirDrop", "Show in Finder", "Hide from Cra"])
        #expect(MediaLibrary.Action.allCases.filter(\.startsGroup) == [.sendMessage, .showInFinder, .hide])
        #expect(MediaLibrary.isVideo("/x/clip.MOV"))
    }

    /// The scan applies the search (PR #1030), so a search that finds nothing scans nothing: that's "No matches", not
    /// the empty folders' "Nothing here yet!".
    @Test func aSearchThatFindsNothingSaysNoMatches() {
        #expect(MediaLibrary.emptyState(scanned: [], query: "").title == "Nothing here yet!")
        #expect(MediaLibrary.emptyState(scanned: [], query: "").explains)
        #expect(MediaLibrary.emptyState(scanned: [], query: "holiday").title == "No matches")
        #expect(!MediaLibrary.emptyState(scanned: [], query: "holiday").explains)
        #expect(MediaLibrary.emptyState(scanned: [], query: "  ").title == "Nothing here yet!")
    }
}
