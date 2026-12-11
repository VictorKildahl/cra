import CraCore
import Foundation
import Testing

/// Screenshots in the downloads list, as Arc's Library button had them: the ones the system took
/// lately show up by themselves next to the downloads (byearc's "Screenshots in Library").
struct ScreenshotFeedTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func shot(_ name: String, minutesAgo m: Double, folder: String = "/Users/me/Desktop") -> ScreenshotFeed.Shot {
        .init(path: folder + "/" + name, date: now.addingTimeInterval(-m * 60))
    }

    /// The last day's screenshots and screen recordings show, oldest first; older ones, hidden ones,
    /// the system's dotted file while it is still being written, and other kinds don't.
    @Test func listsTheLastDaysScreenshotsOnly() {
        let shots = [
            shot("Screenshot 2026-11-25 at 20.10.00.png", minutesAgo: 5),
            shot("Screen Recording 2026-11-25 at 19.00.00.mov", minutesAgo: 70),
            shot("Screenshot 2026-11-24 at 09.00.00.png", minutesAgo: 25 * 60),
            shot("Hidden one.png", minutesAgo: 2),
            shot(".Screenshot 2026-11-25 at 20.14.00.png", minutesAgo: 1),
            shot("Screenshot.txt", minutesAgo: 3),
            shot("Shot moved to Pictures.heic", minutesAgo: 10, folder: "/Users/me/Pictures"),
        ]
        let rows = ScreenshotFeed.entries(shots, enabled: true, hidden: ["/Users/me/Desktop/Hidden one.png"], downloads: [], now: now)
        #expect(rows.map(\.name) == ["Screen Recording 2026-11-25 at 19.00.00.mov", "Shot moved to Pictures.heic",
                                     "Screenshot 2026-11-25 at 20.10.00.png"])
        #expect(rows.last?.date == now.addingTimeInterval(-300))
    }

    /// Unticking Screenshots in the Library button's "Show media" menu takes them out of the list
    /// (Arc's source preference); it is ticked by default.
    @Test func showMediaScreenshotsTickTurnsItOff() {
        let shots = [shot("Screenshot a.png", minutesAgo: 1)]
        var settings = AppSettings()
        settings.mediaLibraryEnabled = true
        #expect(ScreenshotFeed.enabled(settings))
        settings.mediaFolders = [.desktop, .downloads]
        #expect(!ScreenshotFeed.enabled(settings))
        #expect(ScreenshotFeed.entries(shots, enabled: false, hidden: [], downloads: [], now: now).isEmpty)
        #expect(AppSettings().mediaFolders.contains(.screenshots))
    }

    /// Arc listed screenshots on the Library button only once Library ▸ Media was on
    /// (`isOnboardedToMediaPage`), off in a new Arc: until Show Media is pressed, hovering the
    /// button shows downloads alone, whatever the Screenshots tick says.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1468"))
    func screenshotsWaitForShowMedia() {
        var settings = AppSettings()
        #expect(!settings.mediaLibraryEnabled && settings.mediaFolders.contains(.screenshots))
        #expect(!ScreenshotFeed.enabled(settings))
        settings.mediaLibraryEnabled = true
        #expect(ScreenshotFeed.enabled(settings))
    }

    /// A row keeps its id while Spotlight reports the file again, so the list doesn't redraw it as new;
    /// a file reported twice is one row, and one already listed as a download isn't listed again.
    @Test func oneStableRowPerFile() {
        let a = shot("Screenshot a.png", minutesAgo: 3)
        let dl = DownloadList.Entry(id: UUID(), path: "/Users/me/Desktop/Screenshot b.png", date: now)
        let rows = ScreenshotFeed.entries([a, a, shot("Screenshot b.png", minutesAgo: 1)], enabled: true, hidden: [], downloads: [dl], now: now)
        #expect(rows.map(\.name) == ["Screenshot a.png"])
        #expect(rows[0].id == ScreenshotFeed.id(for: a.path))
        #expect(ScreenshotFeed.id(for: a.path) != ScreenshotFeed.id(for: "/Users/me/Desktop/Screenshot b.png"))
    }

    /// Spotlight looks in the folders Arc watches for files with the screen-capture mark: the system's screenshot
    /// folder, the Desktop, Documents and Downloads, each once, and only those that are there. The whole home folder
    /// held 25,265 screen captures of one day, a screen recorder's frames, and listing them held Cra's main thread for 8
    /// to 17 s at a time. Only when none of them is known or there does Spotlight look in the home folder, as Spotlight
    /// given a folder that does not exist returns every screen capture of the home folder anyway.
    @Test func spotlightSearchesArcsFoldersOnly() {
        let folders: Set<String> = ["/Users/me/Desktop", "/Users/me/Documents", "/Users/me/Downloads", "/Users/me/Pictures/Shots"]
        func scope(_ screenshots: String?, documents: String? = "/Users/me/Documents") -> ScreenshotFeed.Scope {
            ScreenshotFeed.scope(screenshotFolder: screenshots, desktop: "/Users/me/Desktop", documents: documents,
                                 downloads: "/Users/me/Downloads", isFolder: { folders.contains($0) })
        }
        #expect(scope("/Users/me/Desktop") == .folders(["/Users/me/Desktop", "/Users/me/Documents", "/Users/me/Downloads"]))
        #expect(scope("/Users/me/Pictures/Shots")
            == .folders(["/Users/me/Pictures/Shots", "/Users/me/Desktop", "/Users/me/Documents", "/Users/me/Downloads"]))
        #expect(scope("/Volumes/Shots", documents: "/Users/me/Gone") == .folders(["/Users/me/Desktop", "/Users/me/Downloads"]))
        #expect(scope(nil) == .folders(["/Users/me/Desktop", "/Users/me/Documents", "/Users/me/Downloads"]))
        #expect(ScreenshotFeed.scope(screenshotFolder: nil, desktop: nil, documents: "/Users/me/Gone", downloads: nil,
                                     isFolder: { folders.contains($0) }) == .home)
    }

    /// An update over Spotlight's results as the watcher's query gives them: result i, one second newer than result
    /// i - 1, with its dates in the query's value list (`valueListAttributes`; nil for any other attribute, as the path),
    /// and an NSMetadataItem that answers every attribute with one synchronous round trip to Spotlight, counted in
    /// `itemReads` per attribute.
    func update(_ paths: [String], hidden: Set<String> = [], downloaded: Set<String> = [],
                itemReads: inout [String: Int]) -> [ScreenshotFeed.Shot] {
        let dates = paths.indices.map { now.addingTimeInterval(Double($0 - paths.count)) }
        return ScreenshotFeed.shots(count: paths.count, hidden: hidden, downloaded: downloaded, listed: { attribute, i in
            ["kMDItemFSCreationDate", "kMDItemFSContentChangeDate"].contains(attribute)
                && ScreenshotFeed.valueListAttributes.contains(attribute) ? dates[i] : nil
        }, item: { attribute, i in
            itemReads[attribute, default: 0] += 1
            return attribute == "kMDItemPath" ? paths[i] : dates[i]
        })
    }

    /// The freeze's cause: an NSMetadataItem's value(forAttribute:) asks Spotlight for a date, one synchronous round trip
    /// per result on the main thread, 8 to 17 s for a day of a screen recorder's frames. Every date comes from the
    /// query's value list, which holds the creation date; an item is asked for its path alone.
    @Test func anUpdateReadsEveryDateFromTheQuerysValueList() {
        var itemReads: [String: Int] = [:]
        let shots = update((0..<2_000).map { "/Users/me/Desktop/frame \($0).png" }, itemReads: &itemReads)
        #expect(ScreenshotFeed.valueListAttributes.contains("kMDItemFSCreationDate"))
        #expect(itemReads["kMDItemFSCreationDate", default: 0] == 0)
        #expect(itemReads["kMDItemFSContentChangeDate", default: 0] == 0)
        #expect(itemReads == ["kMDItemPath": ScreenshotFeed.readLimit])
        #expect(shots.first == .init(path: "/Users/me/Desktop/frame 1999.png", date: now.addingTimeInterval(-1)))
    }

    /// An update reads every result's date, which the query gathered itself, and the path of the newest
    /// `readLimit` only: 25,000 marked frames cost one hundred path reads, not 25,000, and the newest stay in the list.
    @Test func anUpdateReadsThePathsOfTheNewestResultsOnly() {
        let count = 25_000
        var itemReads: [String: Int] = [:]
        let shots = update((0..<count).map { "/Users/me/Desktop/frame \($0).png" }, itemReads: &itemReads)
        #expect(itemReads["kMDItemPath", default: 0] <= ScreenshotFeed.readLimit)
        #expect(shots.count == ScreenshotFeed.readLimit)
        #expect(Set(shots.map(\.path)) == Set((count - ScreenshotFeed.readLimit..<count).map { "/Users/me/Desktop/frame \($0).png" }))
        #expect(shots.first { $0.path.hasSuffix("frame 24999.png") }?.date == now.addingTimeInterval(-1))
        let noPath = ScreenshotFeed.shots(count: 3, hidden: [], downloaded: [], listed: { _, _ in now }) { _, i in
            i == 1 ? nil : "/Users/me/Desktop/\(i).png"
        }
        #expect(noPath.count == 2)
    }

    /// The cut to `readLimit` comes after what the list leaves out: newer captures that are hidden, dotted, of another
    /// kind or listed as downloads take no place in it, so they never push an older screenshot out of the list.
    @Test func onlyWhatTheListShowsTakesAPlaceInTheCut() {
        let visible = ["/Users/me/Desktop/Screenshot a.png", "/Users/me/Desktop/Screenshot b.png"]
        let newer = (0..<ScreenshotFeed.readLimit).map { i in
            ["/Users/me/Desktop/Hidden \(i).png", "/Users/me/Desktop/.Screenshot \(i).png", "/Users/me/Desktop/frame \(i).raw",
             "/Users/me/Downloads/Screenshot \(i).png"][i % 4]
        }
        let hidden = Set(newer.filter { $0.contains("/Hidden ") }), downloaded = Set(newer.filter { $0.contains("/Downloads/") })
        var itemReads: [String: Int] = [:]
        let shots = update(visible + newer, hidden: hidden, downloaded: downloaded, itemReads: &itemReads)
        #expect(shots.map(\.path) == visible.reversed())
        #expect(ScreenshotFeed.entries(shots, enabled: true, hidden: hidden, downloads: [], now: now).map(\.path) == visible)
    }

    /// A test run names its screenshot folder (`~` is the home folder); without one, the system's is used.
    @Test func aTestRunNamesItsScreenshotFolder() {
        let key = ScreenshotFeed.folderEnvironmentKey
        #expect(ScreenshotFeed.folder(environment: [:], system: "/Users/me/Desktop") == "/Users/me/Desktop")
        #expect(ScreenshotFeed.folder(environment: [key: "/tmp/shots"], system: "/Users/me/Desktop") == "/tmp/shots")
        #expect(ScreenshotFeed.folder(environment: [key: "~/Movies"], system: nil) == NSHomeDirectory() + "/Movies")
        #expect(ScreenshotFeed.folder(environment: [key: "shots"], system: nil) == nil)
    }

    /// In the tray a screenshot takes its place among the downloads by date, as a finished file
    /// (draggable, with Open, Copy, Show in Finder), and the tray still shows the newest few.
    @Test func trayMixesScreenshotsWithDownloadsByDate() {
        let d1 = DownloadList.Entry(id: UUID(), path: "/Downloads/old.zip", date: now.addingTimeInterval(-3600))
        let d2 = DownloadList.Entry(id: UUID(), path: "/Downloads/new.pdf", date: now.addingTimeInterval(-60))
        let shots = ScreenshotFeed.entries([shot("Screenshot a.png", minutesAgo: 10), shot("Screenshot gone.png", minutesAgo: 5)],
                                           enabled: true, hidden: [], downloads: [d1, d2], now: now)
        let rows = DownloadList.tray(entries: [d1, d2], live: [], screenshots: shots, limit: 2,
                                     fileExists: { !$0.hasSuffix("gone.png") })
        #expect(rows.map(\.name) == ["Screenshot a.png", "new.pdf"])
        guard case .finished = rows[0] else { Issue.record("a screenshot is a finished file"); return }
        #expect(DownloadMenu.sections(for: rows[0], fileExists: { _ in true }).first == [.open, .copy, .showInFinder])
    }
}
