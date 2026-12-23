import Foundation

/// The downloads Cra lists: finished files (kept in downloads.json) and downloads Chromium is still
/// reporting on, or that ended without a file (this session only). Two places show them: the tray
/// over the Library button and Library ▸ Downloads.
public enum DownloadList {
    /// A finished download, as saved in downloads.json.
    public struct Entry: Codable, Identifiable, Equatable, Sendable {
        public let id: UUID
        public var path: String
        public var date: Date
        /// The profile folder it was downloaded in ("Default", "Profile 2"; nil before 8 Nov 2026),
        /// for Arc's Filter ▸ Profiles on Library ▸ Downloads.
        public var profile: String?
        /// Downloaded in an incognito window: listed only in incognito windows and never written to
        /// downloads.json, as Chrome keeps incognito downloads out of its history (#899).
        public var incognito = false

        public init(id: UUID, path: String, date: Date, profile: String? = nil, incognito: Bool = false) {
            self.id = id
            self.path = path
            self.date = date
            self.profile = profile
            self.incognito = incognito
        }

        private enum CodingKeys: String, CodingKey { case id, path, date, profile }

        public var name: String { (path as NSString).lastPathComponent }
    }

    /// A download Chromium is still reporting on, or one that ended without a file.
    public struct Live: Identifiable, Equatable, Sendable {
        public let id: UInt32
        public var name: String
        public var path: String
        public var started: Date
        public var received: Int64
        public var total: Int64
        public var percent: Int
        public var bytesPerSecond: Double?
        /// The last point the speed was measured from.
        public var sampleBytes: Int64 = 0
        public var sampleAt = Date.distantPast
        public var failed = false
        public var cancelled = false
        /// Paused from its menu (#272): still in progress for Chromium, so quitting would cancel it.
        public var paused = false
        /// When Chromium last reported on it.
        public var updated: Date
        /// When it last received bytes (Chromium reports a stalled one again and again, unchanged).
        public var moved: Date
        /// From an incognito window: listed only in incognito windows (#899).
        public var incognito = false
        /// The host of the download's address: a cancelled row names its site, as Arc's does (#1747).
        public var host: String?
        /// The download's address, as Chromium last reported it: the watchdog's ending of a download Chromium went quiet
        /// about carries it, so Tidy Downloads still has it (#1948).
        public var url = ""

        public init(id: UInt32, name: String, path: String, started: Date, received: Int64, total: Int64, percent: Int, updated: Date) {
            self.id = id
            self.name = name
            self.path = path
            self.started = started
            self.received = received
            self.total = total
            self.percent = percent
            self.updated = updated
            moved = updated
        }

        /// Still in progress, paused or not.
        public var running: Bool { !failed && !cancelled }
        public var row: DownloadRow.State {
            failed ? .failed : cancelled ? .cancelled : paused ? .paused
                : .downloading(received: received, total: total, bytesPerSecond: bytesPerSecond)
        }
    }

    /// How far the downloads still in progress have got together, 0…1, for the ring on the Library
    /// button (#272); nil when none is. One whose size isn't known yet counts as not started.
    public static func progress(_ live: [Live]) -> Double? {
        let running = live.filter(\.running)
        guard !running.isEmpty else { return nil }
        let total = running.reduce(Int64(0)) { $0 + max(0, $1.total) }
        guard total > 0 else { return 0 }
        let received = running.reduce(Int64(0)) { $0 + ($1.total > 0 ? min($1.received, $1.total) : 0) }
        return min(1, Double(received) / Double(total))
    }

    /// How long a running download can go without receiving a byte before the bin stops waiting
    /// for it.
    public static let stuckAfter: TimeInterval = 30

    /// Whether the bin over the Library button stays for these downloads: one still running whose
    /// ring is worth watching (#272). A paused one stays until it resumes or is cancelled. A running
    /// one that hasn't received a byte for `stuckAfter` doesn't hold it: two downloads that never got
    /// a file name sat at "0 bytes", and their bin stayed over the sidebar's buttons for good (#491).
    /// The row keeps showing it, with Cancel in its menu.
    public static func holdsBin(_ live: [Live], now: Date) -> Bool {
        live.contains { $0.running && ($0.paused || now.timeIntervalSince($0.moved) < stuckAfter) }
    }

    /// The live rows once Chrome has dropped download `id` from its own list: an extension erased it
    /// (chrome.downloads.erase, as Free Download Manager's does to each download it takes over) or
    /// chrome://downloads' Remove took it out. Its row leaves with it, as it leaves chrome://downloads; it had
    /// stayed as "Cancelled" for the rest of the session (#1382). Finished files aren't Chrome's list but
    /// Cra's own (downloads.json), as Arc's are: only Hide from Cra or Move to Trash takes them out.
    public static func removedByChrome(_ id: UInt32, from live: [Live]) -> [Live] { live.filter { $0.id != id } }

    /// How a download that Chromium has gone quiet about ended, by its file on disk.
    public enum Ending: Equatable, Sendable { case complete, cancelled }

    /// What the file says about a running download Chromium hasn't reported on for a while
    /// (MainWindowController's watchdog): nil while it may still be running. `partialBesideIt` is
    /// `<path>.crdownload`, `size` the file at `path` (nil when there is none).
    ///
    /// No file doesn't mean cancelled: the engine reports every cancel itself, and while a download
    /// Safe Browsing may check runs it writes to "Unconfirmed <n>.crdownload" instead, so neither file
    /// is there: a download that got no bytes for a few seconds read as Cancelled (#895).
    public static func quietEnding(total: Int64, partialBesideIt: Bool, size: Int64?) -> Ending? {
        if partialBesideIt { return nil }
        guard let size else { return nil }
        return total > 0 && size >= total ? .complete : nil
    }

    /// A row in either list.
    public enum Listed: Identifiable, Equatable, Sendable {
        case finished(Entry)
        case live(Live)

        /// Only finished files age. Even the time left changes on Chromium's reports, not between them.
        public var trayShowsAge: Bool {
            if case .finished = self { return true }
            return false
        }

        public var id: String {
            switch self {
            case .finished(let e): return e.id.uuidString
            case .live(let l): return "live-\(l.id)"
            }
        }
        public var date: Date {
            switch self {
            case .finished(let e): return e.date
            case .live(let l): return l.started
            }
        }
        public var path: String {
            switch self {
            case .finished(let e): return e.path
            case .live(let l): return l.path
            }
        }
        public var name: String {
            switch self {
            case .finished(let e): return e.name
            case .live(let l): return l.name
            }
        }
    }

    /// One entry per file: where several name the same path, the newest, since the file there is that
    /// download now. A file deleted and then downloaded again to the same name brought its old row back
    /// beside the new one (#898). The history keeps both: Tidy Downloads may still move the older file
    /// to its new name and its entry with it.
    public static func newestPerPath(_ entries: [Entry]) -> [Entry] {
        var newest: [String: Entry] = [:]
        for e in entries where newest[e.path].map({ e.date.isAtOrAfter($0.date) }) ?? true { newest[e.path] = e }
        return entries.filter { newest[$0.path]?.id == $0.id }
    }

    /// What downloads.json keeps: never an incognito download (#899).
    public static func saved(_ entries: [Entry]) -> [Entry] { entries.filter { !$0.incognito } }

    /// Only a change in which rows can be listed matters to the address button. A progress
    /// report, even from another window, shouldn't start a new check of the files on disk.
    public enum LibraryPresence: Equatable, Sendable {
        case live
        case history([Entry], incognito: Bool)

        public init(entries: [Entry], live: [Live], incognito: Bool) {
            self = live.contains { $0.incognito == incognito } ? .live : .history(entries, incognito: incognito)
        }

        public func hasRows(fileExists: (String) -> Bool) -> Bool {
            guard case .history(let entries, let incognito) = self else { return true }
            return newestPerPath(entries).reversed().contains { $0.incognito == incognito && fileExists($0.path) }
        }
    }

    /// The tray: the newest `limit` downloads, oldest first: files still on disk, and running,
    /// failed or cancelled ones. Screenshots taken lately (`ScreenshotFeed`) and what else is in the
    /// Downloads folder (`DownloadsFolderFeed`, `folder`) take their place among them by date, as
    /// finished files, as Arc's Library button listed them. A file is one row: a folder file that is
    /// also a download (an incognito one too), a running download's file or a screenshot isn't
    /// listed again. An incognito window lists only incognito downloads, and a normal one none of them (#899).
    public static func tray(entries: [Entry], live: [Live], screenshots: [Entry] = [], folder: [Entry] = [], limit: Int,
                            incognito: Bool = false, fileExists: (String) -> Bool) -> [Listed] {
        let taken = Set(entries.map(\.path) + live.map(\.path) + screenshots.map(\.path))
        let others = incognito ? [] : screenshots + folder.filter { !taken.contains($0.path) }
        let mine = newestPerPath(entries).filter { $0.incognito == incognito } + others
        let finished = mine.filter { fileExists($0.path) }.map(Listed.finished)
        let running = live.filter { $0.incognito == incognito }.map(Listed.live)
        return Array((finished + running).sorted { $0.date < $1.date }.suffix(limit))
    }

    /// Library ▸ Downloads, newest first, narrowed to names containing `query`: the same rows as the
    /// tray, without its limit. A running download is listed too, with its progress (#245); before,
    /// the page showed only finished files, so the one being downloaded was missing exactly where
    /// people go to look for it.
    public static func library(entries: [Entry], live: [Live], query: String, incognito: Bool = false,
                               fileExists: (String) -> Bool) -> [Listed] {
        let needle = query.lowercased().trimmingCharacters(in: .whitespaces)
        let finished = newestPerPath(entries).filter { $0.incognito == incognito && fileExists($0.path) }.map(Listed.finished)
        let running = live.filter { $0.incognito == incognito }.map(Listed.live)
        let all = (finished + running).sorted { $0.date > $1.date }
        return needle.isEmpty ? all : all.filter { $0.name.lowercased().contains(needle) }
    }
}
