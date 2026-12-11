import Foundation

/// Screenshots in the downloads list, as Arc's Library button had them (`HomeBadging`, Arc 1.174.2):
/// a screenshot or screen recording taken with the system (⇧⌘3, ⇧⌘4, ⇧⌘5) shows up by itself in the
/// list that hovering the Library button opens, next to the downloads, ready to drag onto a page or
/// into another app. Arc told screenshots apart by macOS's own mark on the file
/// (`com.apple.metadata:kMDItemIsScreenCapture`); Cra finds the marked files through Spotlight, so
/// nothing reads the Desktop folder to list them, and no other picture in the folder shows.
///
/// Arc listed them only once Library ▸ Media was on (its `isOnboardedToMediaPage`, off in a new
/// Arc, #1468): until Show Media is pressed the list holds downloads alone. The Library button's
/// "Show media" menu ticks Screenshots for this too (Arc's `HomeBadgingSourcePreference`), on by
/// default. A screenshot taken off with Hide from Cra stays off, here and on Library ▸ Media.
public enum ScreenshotFeed {
    /// How long a screenshot stays in the list: the ones taken in the last day.
    public static let window: TimeInterval = 24 * 60 * 60

    /// Where Spotlight looks for screenshots.
    public enum Scope: Equatable, Sendable {
        case home
        case folders([String])
    }

    /// The folders Arc watches for files with the screen-capture mark (Arc 1.177.0's FileQueryClient, whose sources
    /// are the screenshot folder, the Desktop, Documents and Downloads): the system's screenshot folder (Screenshot ▸
    /// Options ▸ Save to, the Desktop by default), then the Desktop, Documents and Downloads, each once, and only those
    /// that are there. The whole home folder also holds every frame a screen recorder saved with the mark: 25,265 in
    /// one day, and listing them held the main thread for seconds. The home folder is left only for when none of them
    /// is known or there, as Spotlight given a folder that does not exist returns every screen capture of the home
    /// folder anyway.
    public static func scope(screenshotFolder: String?, desktop: String?, documents: String?, downloads: String?,
                             isFolder: (String) -> Bool) -> Scope {
        var folders: [String] = []
        for folder in [screenshotFolder, desktop, documents, downloads].compactMap({ $0 })
        where !folders.contains(folder) && isFolder(folder) {
            folders.append(folder)
        }
        return folders.isEmpty ? .home : .folders(folders)
    }

    /// The date attributes the watcher's query gathers with its results (NSMetadataQuery.valueListAttributes). An
    /// update reads every result's date: from the query's value list that asks Spotlight nothing, where an
    /// NSMetadataItem's value(forAttribute:) asks Spotlight once per result, a synchronous round trip on the main thread.
    public static let createdAttribute = "kMDItemFSCreationDate"
    public static let changedAttribute = "kMDItemFSContentChangeDate"
    public static let valueListAttributes = [createdAttribute, changedAttribute]
    /// The path, which the value list doesn't give (it comes back nil) and an NSMetadataItem carries itself.
    public static let pathAttribute = "kMDItemPath"

    /// The most results an update reads a path for: the list shows the newest few.
    public static let readLimit = 100

    /// The shots an update reads from Spotlight's `count` results: every result's date through `listed` (the query's
    /// value list, `valueListAttributes` only), then, newest first as Spotlight's results come in no order, each path
    /// through `item` (the result's NSMetadataItem) until `limit` paths the list can show. A hidden, dotted, other kind
    /// of or downloaded file takes no place, so newer ones never push out an older screenshot the list shows. A day of
    /// a screen recorder's frames then costs about `limit` path reads and `limit` rows for the list to look for on
    /// disk, not one of each per frame.
    public static func shots(count: Int, limit: Int = readLimit, hidden: Set<String>, downloaded: Set<String>,
                             listed: (String, Int) -> Any?, item: (String, Int) -> Any?) -> [Shot] {
        let dates = (0..<count).map { i in
            listed(createdAttribute, i) as? Date ?? listed(changedAttribute, i) as? Date ?? .distantPast
        }
        var found: [Shot] = []
        for i in dates.indices.sorted(by: { dates[$0] != dates[$1] ? dates[$0] > dates[$1] : $0 < $1 }) {
            if found.count == limit { break }
            guard let path = item(pathAttribute, i) as? String, listable(path, hidden: hidden, downloaded: downloaded)
            else { continue }
            found.append(Shot(path: path, date: dates[i]))
        }
        return found
    }

    /// The environment variable in which a test run names its screenshot folder (a scenario's `env` line), so a test
    /// copy finds its marked picture without writing to the Desktop, which macOS asks about first.
    public static let folderEnvironmentKey = "CRA_TEST_SCREENSHOT_DIR"

    /// The screenshot folder: the system's, or the one a test run names in `folderEnvironmentKey` (`~` is the home
    /// folder, as the system's own setting writes it).
    public static func folder(environment: [String: String], system: String?) -> String? {
        guard let named = environment[folderEnvironmentKey].map({ ($0 as NSString).expandingTildeInPath }),
              named.hasPrefix("/") else { return system }
        return named
    }

    /// Screenshots and recordings as the system saves them (Screenshot ▸ Options ▸ format).
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "pdf", "bmp",
                                          "mov", "mp4"]

    /// A file Spotlight found with the screen-capture mark.
    public struct Shot: Equatable, Sendable {
        public var path: String
        public var date: Date
        public init(path: String, date: Date) {
            self.path = path
            self.date = date
        }
    }

    /// Whether the list shows screenshots at all: Library ▸ Media is on (Show Media pressed) and the
    /// "Show media" menu ticks Screenshots.
    public static func enabled(_ settings: AppSettings) -> Bool {
        settings.mediaLibraryEnabled && settings.mediaFolders.contains(.screenshots)
    }

    /// The screenshots the list shows, as finished-file rows, newest last: marked files of a
    /// screenshot's kind, taken in the last `window` (none from the future, as a clock change can
    /// leave), not hidden, not dotted (the system's file while it is still being written), and not
    /// already listed as a download. Each keeps one row id for its path, so a row stays put while
    /// Spotlight reports it again.
    public static func entries(_ shots: [Shot], enabled: Bool, hidden: Set<String>, downloads: [DownloadList.Entry],
                               now: Date) -> [DownloadList.Entry] {
        guard enabled else { return [] }
        let downloaded = Set(downloads.map(\.path))
        var seen = Set<String>()
        return shots
            .filter { shot in
                let age = now.timeIntervalSince(shot.date)
                return listable(shot.path, hidden: hidden, downloaded: downloaded) && age >= -60 && age <= window
                    && seen.insert(shot.path).inserted
            }
            .sorted { $0.date != $1.date ? $0.date < $1.date : $0.path < $1.path }
            .map { DownloadList.Entry(id: id(for: $0.path), path: $0.path, date: $0.date) }
    }

    /// A file the list can show: of a screenshot's kind, not dotted (the system's file while it is still being written),
    /// not hidden, and not already listed as a download.
    static func listable(_ path: String, hidden: Set<String>, downloaded: Set<String>) -> Bool {
        let name = (path as NSString).lastPathComponent
        return extensions.contains((name as NSString).pathExtension.lowercased()) && !name.hasPrefix(".")
            && !hidden.contains(path) && !downloaded.contains(path)
    }

    /// One id per path, the same every time (FNV-1a over the path, spread over 16 bytes).
    public static func id(for path: String) -> UUID {
        var a: UInt64 = 0xcbf2_9ce4_8422_2325, b: UInt64 = 0x8422_2325_cbf2_9ce4
        for byte in path.utf8 {
            a = (a ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            b = (b ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 ^ (b >> 29)
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8(truncatingIfNeeded: a >> (8 * i))
            bytes[8 + i] = UInt8(truncatingIfNeeded: b >> (8 * i))
        }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
