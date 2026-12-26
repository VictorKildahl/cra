import CryptoKit
import Foundation

/// Folders of deleted profiles, removed before Chromium starts (it keeps a loaded
/// profile's files open for the rest of the session).
enum ProfileCleanup {
    private static var file: JSONStore<[String]> { JSONStore("deleted-profiles.json") }

    static func schedule(_ directoryName: String) {
        file.saveNow(Array(Set(file.load(or: { [] }) + [directoryName])))
    }

    /// Told each folder name removed (WebKit's data for that profile goes too).
    nonisolated(unsafe) static var removed: ((String) -> Void)?

    /// The Chromium folder's contents, for a caller that picks folders to remove().
    static var chromiumFolders: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.chromiumCache.path)) ?? []
    }

    /// Removes these folders of the Chromium folder now. Call before Chromium initializes.
    static func remove(_ names: [String]) {
        for name in names {
            try? FileManager.default.removeItem(at: AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// The folders `run` removed at this launch: profiles deleted since the last one, which a sidebar backup may still name.
    nonisolated(unsafe) private(set) static var removedAtLaunch: Set<String> = []

    /// Call before Chromium initializes.
    static func run() {
        let names = file.load(or: { [] })
        guard !names.isEmpty else { return }
        removedAtLaunch = Set(names)
        // A removed tab container's folder goes the same way (#1535).
        for name in names where ChromiumProfileFolder.removable(name) {
            try? FileManager.default.removeItem(at: AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true))
            removed?(name)
        }
        file.saveNow([])
    }
}

enum AppPaths {
    private static var configuredSupportDir: URL {
        // CRA_DATA_DIR runs a second, independent Cra (testing next to the installed one).
        // Finder launches have no shell environment.
        let custom = ProcessInfo.processInfo.environment["CRA_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultSupportDir
    }
    /// The data folder without CRA_DATA_DIR. The dev bundle must still stay out of the signed application's profile
    /// when opened directly.
    static var defaultSupportDir: URL {
        let folder = Bundle.main.bundleIdentifier == "dk.kildahl.cra.dev" ? "CraDev" : "Cra"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folder, isDirectory: true)
    }
    static let supportDir: URL = {
        let base = configuredSupportDir
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // Through any symbolic link, as Chromium names its user data folder: a folder moved to another disk with a
        // link left in its place made every profile but Default fail to load (#906).
        return DataFolderPath.resolved(base)
    }()
    /// Chromium's user-data-dir: an explicit `--user-data-dir=<dir>` (so Playwright, Puppeteer and CDP clients find
    /// `Default/` and `DevToolsActivePort` directly in `<dir>`), or `Chromium/` inside `supportDir`.
    static func resolveChromiumCache(arguments: [String] = CommandLine.arguments,
                                     supportDir: URL = AppPaths.supportDir) -> URL {
        guard let custom = DataFolderPath.chromiumUserDataDir(arguments: arguments) else {
            return supportDir.appendingPathComponent("Chromium", isDirectory: true)
        }
        let base = URL(fileURLWithPath: custom, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return DataFolderPath.resolved(base)
    }
    static let chromiumCache: URL = resolveChromiumCache()
    /// The folder `chromiumCache` will be, without making it or the data folder.
    static func readOnlyChromiumFolder(arguments: [String] = CommandLine.arguments) -> URL {
        DataFolderPath.chromiumUserDataDir(arguments: arguments)
            .map { DataFolderPath.resolved(URL(fileURLWithPath: $0, isDirectory: true)) } ?? readOnlyFile("Chromium")
    }
    static let favicons: URL = {
        let u = supportDir.appendingPathComponent("Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var log: URL { supportDir.appendingPathComponent("chromium.log") }
    static func file(_ name: String) -> URL { supportDir.appendingPathComponent(name) }
    /// Resolves a data-folder file without creating the data folder (used by read-only CLI paths such as `cra doctor --mcp`).
    static func readOnlyFile(_ name: String) -> URL {
        DataFolderPath.resolved(configuredSupportDir).appendingPathComponent(name)
    }
}

/// Where every JSONStore encodes and writes, one file at a time and in call order. Off the
/// main thread, which is also Chromium's UI thread: encoding a 2000-entry archive.json
/// took ~30 ms there, two to four dropped frames after every tab switch.
let persistenceQueue = DispatchQueue(label: "dk.kildahl.cra.persistence", qos: .utility)

/// Returns once every write already running or queued to run now has finished (a save still waiting out its delay is
/// not one). StoreTests calls it before it empties the data folder between tests.
func waitForPersistenceWrites() {
    persistenceQueue.sync {}
}

/// A file as it was left: another file under its name, or the same one written to since, has another stamp.
struct FileStamp: Equatable {
    let inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
    }
}

/// What a store last wrote to its file, and the file that left.
struct WrittenFile {
    let digest: SHA256.Digest
    let stamp: FileStamp

    static func checksum(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}

/// One JSON file, loaded once, saved with a short debounce. Writes are atomic
/// and the previous version is kept as `<name>.bak`, which is what Arc does
/// with its timestamped Storable*.json copies, minus the pile-up.
final class JSONStore<T: Codable>: @unchecked Sendable {
    private enum Pending {
        case eager(work: DispatchWorkItem, value: T)
        case lazy(work: DispatchWorkItem, make: () -> T?)

        var work: DispatchWorkItem {
            switch self {
            case .eager(let work, _), .lazy(let work, _): return work
            }
        }
    }

    let url: URL
    private let lock = NSLock()
    private var pending: Pending?
    /// When `pending` runs (`saveWithin` keeps it). Read and set under `lock`.
    private var pendingDue: DispatchTime?
    /// Delay of the waiting `pending` save so only a longer delay keeps an earlier deadline. Read and set under `lock`.
    private var pendingDelay: TimeInterval?
    /// What this store last wrote and the file it left, so the same bytes are not written again. On `persistenceQueue`.
    private(set) var written: WrittenFile?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(_ name: String, prettyPrinted: Bool = true) {
        url = AppPaths.file(name)
        let e = JSONEncoder()
        if prettyPrinted { e.outputFormatting = [.prettyPrinted, .sortedKeys] }
        e.dateEncodingStrategy = .iso8601
        encoder = e
    }

    deinit {
        pending?.work.cancel()
    }

    private func cancelPending() {
        lock.lock()
        let old = pending
        pending = nil
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        old?.work.cancel()
    }

    func load(or fallback: () -> T) -> T {
        loadWithData(or: fallback).value
    }

    // Set before a protected load returns, checked by every save.
    private var writesBlocked = false
    /// Its file couldn't be read, so nothing is written over it until the next launch.
    var isProtected: Bool { lock.withLock { writesBlocked } }

    /// Only the sidebar opts in. A read failure isn't a decode failure: never replace an
    /// inaccessible file with fresh state. A missing file, including an intentional reset, starts fresh.
    func loadProtectingBackup(or fallback: () -> T, read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> (value: T, backup: T?) {
        let data: Data
        do { data = try read(url) }
        catch {
            if !Self.missing(error) { blockWrites(error) }
            return (fallback(), nil)
        }
        do { return (try decode(data), nil) }
        catch {
            let fm = FileManager.default
            var destination = url.appendingPathExtension("corrupt")
            if fm.fileExists(atPath: destination.path) { destination = destination.appendingPathExtension(UUID().uuidString) }
            do {
                let saved = try preserveBackup(read: read)
                try fm.moveItem(at: url, to: destination)
                CraLog.fault("\(url.lastPathComponent) unreadable, set aside as \(destination.lastPathComponent): \(error)")
                return (fallback(), saved)
            } catch {
                blockWrites(error)
                return (fallback(), nil)
            }
        }
    }

    /// Protect the backup *before* moving the primary. An interruption can then be retried.
    private func preserveBackup(read: (URL) throws -> Data) throws -> T? {
        let backup = url.appendingPathExtension("bak")
        let bytes: Data
        do { bytes = try read(backup) }
        catch where Self.missing(error) { return nil }
        guard let value = try? decoder.decode(T.self, from: bytes) else { return nil }
        // A second normal save replaces .bak, even after a fresh start. Keep the validated
        // bytes outside that rotation. A second incident must not clobber the first one.
        var recovery = url.appendingPathExtension("recovery")
        if FileManager.default.fileExists(atPath: recovery.path) {
            if (try? Data(contentsOf: recovery)) == bytes { return value }
            recovery = recovery.appendingPathExtension(UUID().uuidString)
        }
        try bytes.write(to: recovery, options: .withoutOverwriting)
        return value
    }

    private static func missing(_ error: Error) -> Bool {
        (error as? CocoaError)?.code == .fileReadNoSuchFile || (error as? POSIXError)?.code == .ENOENT
    }

    private func blockWrites(_ error: Error) {
        lock.withLock { writesBlocked = true }
        CraLog.fault("\(url.lastPathComponent) saves suspended to protect unreadable data: \(error.localizedDescription)")
    }

    private func decode(_ data: Data) throws -> T {
        try Perf.time(.jsonLoad) { try decoder.decode(T.self, from: data) }
    }

    /// Reads the file once, returning the decoded value alongside its raw bytes (nil when missing or unreadable)
    /// and whether decoding failed (in which case the file is set aside as `.corrupt`).
    func loadWithData(or fallback: () -> T, read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> (value: T, data: Data?, corrupt: Bool) {
        guard let data = try? read(url) else { return (fallback(), nil, false) }
        do { return (try decode(data), data, false) } catch {
            // Corrupt file: keep it aside for forensics and start fresh.
            CraLog.fault("\(url.lastPathComponent) unreadable, set aside as .corrupt: \(error)")
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            return (fallback(), data, true)
        }
    }

    func save(_ value: T, delay: TimeInterval = 0.4) {
        schedule(on: persistenceQueue, delay: delay) { .eager(work: $0, value: value) }
    }

    /// Defers building the snapshot until the debounce timer fires (or `flush()`), so rapid
    /// updates never allocate throwaway snapshots on the caller's thread. Runs `make` on the main queue and
    /// encodes/writes on `persistenceQueue`. A snapshot whose owner is gone skips the write.
    func save(delay: TimeInterval = 0.4, make: @escaping () -> T?) {
        schedule(on: .main, delay: delay) { .lazy(work: $0, make: make) }
    }

    /// For a big file that changes at every page or tab switch: the first change starts the wait and the later ones join
    /// it, so the file is written at most once per `window`, and never put off for as long as changes keep coming (`save`
    /// starts its delay over). A save already due sooner keeps its time.
    func saveWithin(_ window: TimeInterval, make: @escaping () -> T?) {
        lock.lock()
        let due = pendingDue
        var waits = false
        if case .lazy? = pending { waits = true }
        lock.unlock()
        let left = due.map { max(0, Double(Int64(bitPattern: $0.uptimeNanoseconds &- DispatchTime.now().uptimeNanoseconds)) / 1e9) }
        // A waiting lazy save builds its snapshot when it fires, this change included.
        if waits, let left, left <= window { return }
        schedule(on: .main, delay: min(window, left ?? window), keepEarlierDue: true) { .lazy(work: $0, make: make) }
    }

    /// Eager variant of `saveWithin(_:make:)`: updates the pending payload without pushing back an earlier deadline.
    func saveWithin(_ window: TimeInterval, _ value: T) {
        schedule(on: persistenceQueue, delay: window, keepEarlierDue: true) { .eager(work: $0, value: value) }
    }

    private func schedule(on queue: DispatchQueue, delay: TimeInterval, keepEarlierDue: Bool = false,
                          snapshot: (DispatchWorkItem) -> Pending) {
        // Only pending owns the snapshot. A cancelled timer can stay queued until its deadline.
        weak var scheduled: DispatchWorkItem?
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let current = self.pending, current.work === scheduled else {
                self.lock.unlock()
                return
            }
            self.pending = nil
            self.pendingDue = nil
            self.pendingDelay = nil
            self.lock.unlock()
            switch current {
            case .eager(_, let value):
                self.write(value)
            case .lazy(_, let make):
                guard let value = make() else { return }
                persistenceQueue.async { [weak self] in self?.write(value) }
            }
        }
        scheduled = item
        let requested = DispatchTime.now() + delay
        lock.lock()
        let old = pending
        let due: DispatchTime
        let effectiveDelay: TimeInterval
        // Keep the earlier deadline only when asking for a longer delay (or joining a window) so short bursts still coalesce.
        if let oldDue = pendingDue, let oldDelay = pendingDelay,
           (delay > oldDelay || keepEarlierDue) && oldDue < requested {
            due = oldDue
            effectiveDelay = min(oldDelay, delay)
        } else {
            due = requested
            effectiveDelay = delay
        }
        pending = snapshot(item)
        pendingDue = due
        pendingDelay = effectiveDelay
        lock.unlock()
        old?.work.cancel()
        queue.asyncAfter(deadline: due, execute: item)
    }

    /// Writes before returning (quit, launch-time bookkeeping), after any write in flight.
    @discardableResult
    func saveNow(_ value: T) -> Bool {
        cancelPending()
        return persistenceQueue.sync { write(value) }
    }

    /// Deletes the file and its .bak, after any write in flight; a save still waiting out its delay never writes.
    func remove() {
        cancelPending()
        let url = url
        persistenceQueue.async {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("bak"))
        }
    }

    /// Writes a save still waiting out its delay now, after any write in flight, as saveNow does: a test that reads the
    /// file next, as a relaunch would, waits for nothing.
    func flush() {
        lock.lock()
        guard let current = pending else {
            lock.unlock()
            return
        }
        pending = nil
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        current.work.cancel()
        let value: T
        switch current {
        case .eager(_, let v): value = v
        case .lazy(_, let make):
            guard let snapshot = make() else { return }
            value = snapshot
        }
        persistenceQueue.sync { _ = write(value) }
    }

    /// Schedules any pending debounced write immediately on `persistenceQueue` without blocking the caller.
    func flushAsync() {
        lock.lock()
        guard let current = pending else {
            lock.unlock()
            return
        }
        pending = nil
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        current.work.cancel()
        let value: T
        switch current {
        case .eager(_, let v): value = v
        case .lazy(_, let make):
            guard let snapshot = make() else { return }
            value = snapshot
        }
        persistenceQueue.async { [weak self] in _ = self?.write(value) }
    }

    /// Whether a save waits out its delay.
    var isWaiting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending != nil
    }

    /// `flush` without waiting for the disk, or for a big file being written ahead of it: `done` runs on the main queue
    /// once it is written, or on its next turn when nothing waited.
    func writeOut(then done: @escaping () -> Void) {
        lock.lock()
        let current = pending
        pending = nil
        pendingDue = nil
        pendingDelay = nil
        lock.unlock()
        current?.work.cancel()
        let value: T?
        switch current {
        case .eager(_, let v)?: value = v
        case .lazy(_, let make)?: value = make()
        case nil: value = nil
        }
        persistenceQueue.async { [self] in
            if let value { write(value) }
            DispatchQueue.main.async(execute: done)
        }
    }

    /// Writes `data` over the file at `url` atomically, keeping the previous version as `<name>.bak`.
    /// The existing file is hard-linked (or copied) to a temp backup and renamed over `.bak` before
    /// the new temp file is renamed over `url` in one syscall, so `url` is never missing mid-write.
    static func replace(_ url: URL, with data: Data, afterBackup: (() throws -> Void)? = nil) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
        if exists && isDir.boolValue {
            throw POSIXError(.EISDIR)
        }
        let dir = url.deletingLastPathComponent()
        let bak = url.appendingPathExtension("bak")
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        let bakTmp = dir.appendingPathComponent(".\(url.lastPathComponent).bak.tmp-\(UUID().uuidString)")
        try data.write(to: tmp)
        var createdBakTmp = false
        defer {
            try? fm.removeItem(at: tmp)
            if createdBakTmp { try? fm.removeItem(at: bakTmp) }
        }
        if exists {
            if link(url.path, bakTmp.path) == 0 {
                createdBakTmp = true
            } else {
                try fm.copyItem(at: url, to: bakTmp)
                createdBakTmp = true
            }
            guard rename(bakTmp.path, bak.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            createdBakTmp = false
            try afterBackup?()
        }
        guard rename(tmp.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Encodes and writes at once; only on `persistenceQueue`.
    @discardableResult
    func write(_ value: T) -> Bool {
        guard !lock.withLock({ writesBlocked }) else { return false }
        let started = Perf.now()
        defer { Perf.time(.jsonSave, ms: Perf.ms(since: started)) }
        let data: Data
        do { data = try encoder.encode(value) } catch {
            CraLog.fault("\(url.lastPathComponent) not saved, encoding failed: \(error)")
            return false
        }
        let digest = SHA256.hash(data: data)
        // The same bytes are on disk already: no write, no .bak swap, nothing for a backup or a virus scanner to read.
        if let written, written.digest == digest, let now = FileStamp(url), now == written.stamp { return true }
        do {
            try Self.replace(url, with: data)
            written = FileStamp(url).map { WrittenFile(digest: digest, stamp: $0) }
            Perf.count(.fileSaved, url.lastPathComponent)
            return true
        } catch {
            CraLog.fault("\(url.lastPathComponent) not saved: \(error.localizedDescription)")
            return false
        }
    }
}
