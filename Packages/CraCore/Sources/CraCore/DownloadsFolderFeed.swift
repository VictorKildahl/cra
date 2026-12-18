import Foundation

/// Whatever lands in the Downloads folder joins the list that hovering the Library button opens, as in Arc, whichever
/// app put it there (#1747): Arc 1.177.0 lists any new file there, not only its own downloads and screenshots. Only
/// that list: Library ▸ Downloads keeps to Cra's own downloads, as Arc's Downloads page does.
///
/// Measured in Arc 1.177.0 (18 Dec 2026, files made in ~/Downloads from Terminal, the hover list read after each):
/// - Only the folder's top level, newest first by the date the file was last changed: a file made just now but dated
///   2024 never showed, one created in 2024 and changed just now showed as "4 seconds ago".
/// - A folder shows as itself, with its own date; the files in it don't.
/// - Left out: names starting with a dot, and Chrome's unfinished downloads (`.crdownload`). Firefox's `.part` and
///   Safari's `.download` show.
/// - A file 12 hours old still showed; how old a file may be and still show was not measured, so there is no limit,
///   as for Cra's own downloads, of which the list shows the newest four whatever their age.
public enum DownloadsFolderFeed {
    /// A file or folder at the Downloads folder's top level, with the date it was last changed.
    public struct File: Equatable, Sendable {
        public var path: String
        public var date: Date
        public init(path: String, date: Date) {
            self.path = path
            self.date = date
        }
    }

    /// How many of the newest a read keeps: the list shows four, and a few more cover those it already lists as Cra's
    /// own downloads or screenshots.
    public static let readLimit = 20

    /// Whether a name at the top of the Downloads folder can be listed: not a dotted one, and not Chrome's file for a
    /// download still running, which Cra's own downloads use too (their row is the download's, not the file's).
    public static func listable(name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && (name as NSString).pathExtension.lowercased() != "crdownload"
    }

    /// The newest of a folder's files, kept as they are read one by one so a folder of a million names is never held
    /// whole: listable ones only, not hidden with Hide from Cra, newest first, at most `limit`.
    public struct Newest: Sendable {
        public private(set) var files: [File] = []
        let hidden: Set<String>
        let limit: Int

        public init(hidden: Set<String> = [], limit: Int = DownloadsFolderFeed.readLimit) {
            self.hidden = hidden
            self.limit = limit
        }

        /// Whether a file of this name and path would be kept, before its date is read.
        public func wants(_ path: String) -> Bool {
            listable(name: (path as NSString).lastPathComponent) && !hidden.contains(path)
        }

        public mutating func add(_ file: File) {
            guard wants(file.path) else { return }
            if files.count == limit, let last = files.last, !Self.newer(file, than: last) { return }
            let at = files.firstIndex { Self.newer(file, than: $0) } ?? files.count
            files.insert(file, at: at)
            if files.count > limit { files.removeLast() }
        }

        /// Newer first; of two as new, by path, so a read gives the same order every time.
        static func newer(_ a: File, than b: File) -> Bool { a.date != b.date ? a.date > b.date : a.path < b.path }
    }

    /// The files as the list's finished-file rows, newest last, each with one row id for its path, so a row stays put
    /// while the folder is read again.
    public static func entries(_ files: [File]) -> [DownloadList.Entry] {
        files.sorted { Newest.newer($1, than: $0) }.map { DownloadList.Entry(id: id(for: $0.path), path: $0.path, date: $0.date) }
    }

    /// What Hide from Cra on one of Cra's own downloads does to its file's path. Its file stays where it was: one at the
    /// Downloads folder's top level would come back as the folder's row if the path weren't hidden too.
    public enum Hiding: Equatable, Sendable {
        /// Not in the folder's list: only the download's row goes.
        case rowOnly
        /// Hidden for good, with the files hidden from Library ▸ Media (saved in settings.json).
        case path
        /// An incognito download's: hidden until Cra quits, and never written down (#899).
        case pathThisRun
    }

    public static func hiding(_ download: DownloadList.Entry, downloadsFolder: String) -> Hiding {
        guard isTopLevel(download.path, of: downloadsFolder) else { return .rowOnly }
        return download.incognito ? .pathThisRun : .path
    }

    /// Whether a path is a file or folder directly in `folder`, not deeper.
    public static func isTopLevel(_ path: String, of folder: String) -> Bool {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        guard path.hasPrefix(base) else { return false }
        let name = path.dropFirst(base.count)
        return !name.isEmpty && !name.contains("/")
    }

    /// One id per path, apart from a screenshot row's for the same path (ScreenshotFeed.id).
    public static func id(for path: String) -> UUID { ScreenshotFeed.id(for: "downloads-folder:" + path) }
}
