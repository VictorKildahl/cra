import Foundation

/// Arc's Library ▸ Media (HomeButton/Pages/Media, Arc 1.172.1): the images and videos in a few
/// of the Mac's folders, newest first, in a two-column grid, searched by file name. Arc reads the
/// folders itself (no Spotlight) and shows nothing until "Show Media" is pressed, since reading
/// Desktop and Documents asks macOS for access. The right-click menu on the Library button picks
/// the folders ("Show media": Documents, Desktop, Screenshots, Arc Captures, Downloads). Captures are
/// what the capture menu's Save to Library keeps, in a folder of Cra's own (#2154).
public enum MediaLibrary {
    public enum Folder: String, Codable, CaseIterable, Sendable {
        case documents, desktop, screenshots, captures, downloads

        public var title: String {
            switch self {
            case .documents: L10n.tr("Documents")
            case .desktop: L10n.tr("Desktop")
            case .screenshots: L10n.tr("Screenshots")
            case .captures: L10n.tr("Cra Captures")
            case .downloads: L10n.tr("Downloads")
            }
        }
    }

    /// The folders Media shows once a capture is saved to the Library: Cra Captures with them, since a capture just saved
    /// there has to be there. A list saved before Cra had that folder doesn't name it.
    public static func showingCaptures(_ folders: [Folder]) -> [Folder] {
        folders.contains(.captures) ? folders : folders + [.captures]
    }

    public struct File: Equatable, Sendable {
        public var path: String
        public var date: Date
        public init(path: String, date: Date) {
            self.path = path
            self.date = date
        }
        public var name: String { (path as NSString).lastPathComponent }
    }

    /// What counts as media: pictures and videos Quick Look can draw.
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "avif",
                                          "mov", "mp4", "m4v"]

    public static func isMedia(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased()) && !(path as NSString).lastPathComponent.hasPrefix(".")
    }

    /// The grid's files: media only, each path once (Screenshots is often the Desktop), newest
    /// first, those whose name holds the query, at most `limit`.
    public static func shown(_ files: [File], query: String, hidden: Set<String> = [], limit: Int = 500) -> [File] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        var seen = Set<String>()
        return files
            .filter { isMedia($0.path) && !hidden.contains($0.path) && seen.insert($0.path).inserted }
            .filter { needle.isEmpty || $0.name.lowercased().contains(needle) }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.path < $1.path }
            .prefix(limit).map { $0 }
    }

    /// Arc's menu on a picked picture or video (its tile's right-click and the preview's ⋯), 8 Nov 2026:
    /// Copy Image, —, Send via iMessage, AirDrop, —, Show in Finder, —, Hide from Arc.
    public enum Action: CaseIterable, Sendable {
        case copy, sendMessage, airDrop, showInFinder, hide

        public func title(isVideo: Bool) -> String {
            switch self {
            case .copy: return isVideo ? L10n.tr("Copy Video") : L10n.tr("Copy Image")
            case .sendMessage: return L10n.tr("Send via iMessage")
            case .airDrop: return "AirDrop"
            case .showInFinder: return L10n.tr("Show in Finder")
            case .hide: return L10n.tr("Hide from Cra")
            }
        }

        /// A line goes before these.
        public var startsGroup: Bool { self == .sendMessage || self == .showInFinder || self == .hide }
    }

    public static func isVideo(_ path: String) -> Bool { ["mov", "mp4", "m4v"].contains((path as NSString).pathExtension.lowercased()) }

    /// What a scan keeps while it reads the folders one file at a time: the newest `limit` media files whose name
    /// holds the query, each path once, the hidden left out. The query and the hidden apply to every file read, not
    /// to the newest 500 after: a search in a Downloads folder of thousands of pictures found only what was among its
    /// newest 500 (30 Nov 2026). Only a file `wants` takes is worth reading the date of, and nothing grows with the
    /// folder: a path met twice (Screenshots is often the Desktop) has one date, so it meets itself among the kept.
    public struct Newest: Sendable {
        private let needle: String
        private let hidden: Set<String>
        private let limit: Int
        /// Newest first, as `shown` orders them.
        public private(set) var files: [File] = []

        public init(query: String, hidden: Set<String> = [], limit: Int = 500) {
            needle = query.trimmingCharacters(in: .whitespaces).lowercased()
            self.hidden = hidden
            self.limit = limit
        }

        /// Whether the file at `path` can be one of them: media, not hidden, its name holding the query.
        public func wants(_ path: String) -> Bool {
            isMedia(path) && !hidden.contains(path) && (needle.isEmpty || (path as NSString).lastPathComponent.lowercased().contains(needle))
        }

        /// A file `wants` took, with its date.
        public mutating func add(_ file: File) {
            guard limit > 0 else { return }
            if files.count == limit, let last = files.last, !Self.newer(file, last) { return }
            var lo = 0, hi = files.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if Self.newer(files[mid], file) { lo = mid + 1 } else { hi = mid }
            }
            if lo < files.count, files[lo].path == file.path { return }
            files.insert(file, at: lo)
            if files.count > limit { files.removeLast() }
        }

        static func newer(_ a: File, _ b: File) -> Bool { a.date != b.date ? a.date > b.date : a.path < b.path }
    }

    /// The walks behind every window's Media page, one at a time. Each page (`Owner`) asks for its own folders, search
    /// and hidden (`Request`) and reads only its own files: with one list for every window, one window's search
    /// replaced another's files, and each change made the other reload and walk again, for ever (Greptile on #1030).
    /// A page that asks again for what it has gets one more identical walk, which changes nothing, so it stops.
    public struct Scans<Request: Hashable & Sendable, Owner: Hashable & Sendable>: Sendable {
        private var wanted: [Owner: Request] = [:]
        private var results: [Owner: [File]] = [:]
        private var queue: [Request] = []
        private var scanning: Request?

        public init() {}

        /// `owner` wants `request` read: the walk to start now, or nil when one runs (it is read after, once).
        public mutating func ask(_ request: Request, for owner: Owner) -> Request? {
            wanted[owner] = request
            guard scanning == nil else {
                if !queue.contains(request) { queue.append(request) }
                return nil
            }
            scanning = request
            return request
        }

        /// The running walk ended: its files go to every page that still wants it. `changed` when a page's files
        /// changed; `next` is the walk to start, skipping those no page wants any more.
        public mutating func finished(_ files: [File]) -> (changed: Bool, next: Request?) {
            guard let done = scanning else { return (false, nil) }
            scanning = nil
            var changed = false
            for (owner, request) in wanted where request == done && results[owner] != files {
                results[owner] = files
                changed = true
            }
            while !queue.isEmpty {
                let next = queue.removeFirst()
                if wanted.values.contains(next) {
                    scanning = next
                    return (changed, next)
                }
            }
            return (changed, nil)
        }

        /// Something changed in the folders: what every page shows is read again, once each, also what the running walk
        /// reads, which may have passed the new file already. The walk to start now, or nil when one runs or no page asks.
        public mutating func foldersChanged() -> Request? {
            for request in wanted.values where !queue.contains(request) { queue.append(request) }
            guard scanning == nil, !queue.isEmpty else { return nil }
            scanning = queue.removeFirst()
            return scanning
        }

        /// What the pages on screen want read: their folders are the ones to watch.
        public var requests: [Request] { Array(wanted.values) }

        /// `owner`'s page is on something else than Media now: nothing is read or watched for it, and its files stay, to
        /// show at once when it comes back.
        public mutating func rest(_ owner: Owner) { wanted[owner] = nil }

        /// What `owner`'s last walk found, nil before its first.
        public func files(for owner: Owner) -> [File]? { results[owner] }

        /// A page gone: its request and files go too.
        public mutating func forget(_ owner: Owner) {
            wanted[owner] = nil
            results[owner] = nil
        }
    }

    /// What Library ▸ Media shows. Until Show Media is pressed it is the introduction, which reads no file; its × leaves
    /// the page open and empty for the rest of the session, as in Arc (#2320), and the introduction is back after a restart.
    public enum Content: Equatable, Sendable { case introduction, nothing, files }

    public static func content(enabled: Bool, introductionClosed: Bool) -> Content {
        enabled ? .files : introductionClosed ? .nothing : .introduction
    }

    /// The Media page with no tile: "Nothing here yet!" with a hint while the folders hold nothing, "No matches" while a
    /// search finds nothing. The scan applies the search itself (Newest), so an empty scan alone doesn't say which.
    public static func emptyState(scanned: [File], query: String) -> (title: String, explains: Bool) {
        scanned.isEmpty && query.trimmingCharacters(in: .whitespaces).isEmpty ? (L10n.tr("Nothing here yet!"), true) : (L10n.tr("No matches"), false)
    }

    /// Two to a row, as Arc's grid lays them out.
    public static func rows(_ files: [File]) -> [[File]] {
        stride(from: 0, to: files.count, by: 2).map { Array(files[$0..<min($0 + 2, files.count)]) }
    }
}
