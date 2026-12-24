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

    /// Two windows on Media searching different things: each gets its own walk's files, and once both have them the
    /// asking again that a change brings (each page reloads) settles after one more identical walk each. With one list
    /// for every window, each walk replaced the other window's files and started its walk again, for ever (Greptile on
    /// #1030).
    @Test func twoWindowsSearchingKeepTheirOwnFilesAndSettle() {
        var scans = MediaLibrary.Scans<String, String>()
        func walk(_ request: String) -> [MediaLibrary.File] { [Self.file("/d/\(request).png", 1)] }
        var started = [scans.ask("cats", for: "one"), scans.ask("dogs", for: "two")].compactMap { $0 }
        #expect(started == ["cats"])
        var walks = 0
        while let request = started.first, walks < 20 {
            started.removeFirst()
            walks += 1
            let (changed, next) = scans.finished(walk(request))
            if let next { started.append(next) }
            if changed { started += [scans.ask("cats", for: "one"), scans.ask("dogs", for: "two")].compactMap { $0 } }
        }
        #expect(walks <= 6)
        #expect(scans.files(for: "one")?.map(\.name) == ["cats.png"])
        #expect(scans.files(for: "two")?.map(\.name) == ["dogs.png"])
    }

    /// A search typed while a walk runs: what was asked for before it, which no page wants now, isn't read.
    @Test func aWalkNoPageWantsIsSkipped() {
        var scans = MediaLibrary.Scans<String, String>()
        #expect(scans.ask("c", for: "one") == "c")
        #expect(scans.ask("ca", for: "one") == nil)
        #expect(scans.ask("cat", for: "one") == nil)
        let cat = [Self.file("/d/cat.png", 1)]
        #expect(scans.finished([]).next == "cat")
        #expect(scans.files(for: "one") == nil)
        #expect(scans.finished(cat) == (true, nil))
        #expect(scans.files(for: "one") == cat)
        scans.forget("one")
        #expect(scans.files(for: "one") == nil && scans.ask("cat", for: "two") == "cat")
    }

    /// A picture exported while the page is open joins it: a change in the folders reads each page's own search again,
    /// once however many changes come while a walk runs, and that walk's own request too, which may have passed the new
    /// file already (X DM, 22 Dec 2026).
    @Test func aChangeInTheFoldersReadsThemAgain() {
        var scans = MediaLibrary.Scans<String, String>()
        #expect(scans.foldersChanged() == nil)
        let before = [Self.file("/d/old.png", 5)], after = [Self.file("/d/new.png", 1)] + before
        #expect(scans.ask("", for: "one") == "")
        #expect(scans.finished(before) == (true, nil))
        #expect(scans.foldersChanged() == "")
        // Two more changes while it reads: one more walk.
        #expect(scans.foldersChanged() == nil && scans.foldersChanged() == nil)
        #expect(scans.finished(before) == (false, ""))
        #expect(scans.finished(after) == (true, nil))
        #expect(scans.files(for: "one") == after)
    }

    /// Off Media, a page reads and watches nothing, and shows what it had when it comes back.
    @Test func aPageOffMediaRests() {
        var scans = MediaLibrary.Scans<String, String>()
        let files = [Self.file("/d/a.png", 1)]
        _ = scans.ask("a", for: "one")
        _ = scans.finished(files)
        #expect(scans.requests == ["a"])
        scans.rest("one")
        #expect(scans.requests.isEmpty && scans.foldersChanged() == nil && scans.files(for: "one") == files)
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

    /// Arc's Show media lists Arc Captures between Screenshots and Downloads. A capture saved to the Library shows there
    /// whatever was ticked before, and the other folders stay as they were.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func aCaptureSavedToTheLibraryShowsInMedia() throws {
        #expect(MediaLibrary.Folder.allCases.map(\.title) == ["Documents", "Desktop", "Screenshots", "Cra Captures", "Downloads"])
        #expect(MediaLibrary.showingCaptures([.downloads]) == [.downloads, .captures])
        #expect(MediaLibrary.showingCaptures([.captures, .desktop]) == [.captures, .desktop])
        // A list saved before there were captures keeps what it had, until one is saved.
        let old = try JSONDecoder().decode([MediaLibrary.Folder].self, from: Data(#"["documents","downloads"]"#.utf8))
        #expect(old == [.documents, .downloads])
    }

    /// The introduction's × leaves Media open and empty; Show Media still shows the files after it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func closingTheIntroductionLeavesMediaOpen() {
        #expect(MediaLibrary.content(enabled: false, introductionClosed: false) == .introduction)
        #expect(MediaLibrary.content(enabled: false, introductionClosed: true) == .nothing)
        for closed in [false, true] { #expect(MediaLibrary.content(enabled: true, introductionClosed: closed) == .files) }
    }
}
