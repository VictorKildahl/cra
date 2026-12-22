import Darwin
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

    /// Call before Chromium initializes.
    static func run() {
        let names = file.load(or: { [] })
        guard !names.isEmpty else { return }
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
    static var chromiumCache: URL { supportDir.appendingPathComponent("Chromium", isDirectory: true) }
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
private let persistenceQueue = DispatchQueue(label: "dk.kildahl.cra.persistence", qos: .utility)

/// Returns once every write already running or queued to run now has finished (a save still waiting out its delay is
/// not one). StoreTests calls it before it empties the data folder between tests.
func waitForPersistenceWrites() { persistenceQueue.sync {} }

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
        lock.unlock()
        old?.work.cancel()
    }

    func load(or fallback: () -> T) -> T {
        guard let data = try? Data(contentsOf: url) else { return fallback() }
        do { return try Perf.time(.jsonLoad) { try decoder.decode(T.self, from: data) } } catch {
            // Corrupt file: keep it aside for forensics and start fresh.
            CraLog.fault("\(url.lastPathComponent) unreadable, set aside as .corrupt: \(error)")
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            return fallback()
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

    private func schedule(on queue: DispatchQueue, delay: TimeInterval, snapshot: (DispatchWorkItem) -> Pending) {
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
        lock.lock()
        let old = pending
        pending = snapshot(item)
        lock.unlock()
        old?.work.cancel()
        queue.asyncAfter(deadline: .now() + delay, execute: item)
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

    @discardableResult
    fileprivate func writeOnPersistenceQueue(_ value: T) -> Bool {
        write(value)
    }

    @discardableResult
    private func write(_ value: T) -> Bool {
        let started = Perf.now()
        defer { Perf.time(.jsonSave, ms: Perf.ms(since: started)) }
        let data: Data
        do { data = try encoder.encode(value) } catch {
            CraLog.fault("\(url.lastPathComponent) not saved, encoding failed: \(error)")
            return false
        }
        do {
            try Self.replace(url, with: data)
            Perf.count(.fileSaved, url.lastPathComponent)
            return true
        } catch {
            CraLog.fault("\(url.lastPathComponent) not saved: \(error.localizedDescription)")
            return false
        }
    }
}

/// Base JSON snapshot paired with an append-only NDJSON journal on `persistenceQueue`.
/// Steady-state updates append small NDJSON lines; deletions, thresholds, torn loads, and quit compact into the base file.
final class JournaledJSONStore<Snapshot: Codable, Op: Codable>: @unchecked Sendable {
    private enum PendingCompact {
        case eager(work: DispatchWorkItem, snapshot: Snapshot)
        case lazy(work: DispatchWorkItem, make: () -> Snapshot?)

        var work: DispatchWorkItem {
            switch self {
            case .eager(let work, _), .lazy(let work, _): return work
            }
        }
    }

    let base: JSONStore<Snapshot>
    let journalURL: URL
    private let compactThresholdOps: Int
    private let compactThresholdBytes: Int
    private let lock = NSLock()
    private var pendingOps: [Op] = []
    private var pendingAppendWork: DispatchWorkItem?
    private var pendingAppendMakeSnapshot: (() -> Snapshot?)?
    private var pendingCompact: PendingCompact?
    private var needsFallbackCompaction = false
    private var fallbackMakeSnapshot: (() -> Snapshot?)?
    private var journalOps = 0
    private var journalBytes = 0
    private let encoder = NDJSONJournal.makeEncoder()
    private let decoder = NDJSONJournal.makeDecoder()

    init(_ baseName: String, journal journalName: String, compactThresholdOps: Int = 256, compactThresholdBytes: Int = 128 * 1024) {
        base = JSONStore<Snapshot>(baseName, prettyPrinted: false)
        journalURL = AppPaths.file(journalName)
        self.compactThresholdOps = max(1, compactThresholdOps)
        self.compactThresholdBytes = max(1024, compactThresholdBytes)
    }

    deinit {
        pendingAppendWork?.cancel()
        pendingCompact?.work.cancel()
    }

    func load(or fallback: () -> Snapshot, replay: (inout Snapshot, [Op]) -> Void) -> Snapshot {
        let result = NDJSONJournal.load(
            baseURL: base.url,
            journalURL: journalURL,
            opType: Op.self,
            decoder: decoder,
            loadBase: { base.load(or: fallback) },
            replay: replay,
            compact: { snapshot in persistenceQueue.sync { writeCompacted(snapshot) } }
        )
        lock.lock()
        journalOps = result.journalOps
        journalBytes = result.journalBytes
        needsFallbackCompaction = false
        fallbackMakeSnapshot = nil
        lock.unlock()
        return result.snapshot
    }

    func append(_ ops: [Op], delay: TimeInterval = 0.4, makeSnapshot: @escaping () -> Snapshot?) {
        guard !ops.isEmpty else { return }
        weak var scheduled: DispatchWorkItem?
        let item = DispatchWorkItem { [weak self] in
            self?.drainPendingAppend(matching: scheduled, sync: false)
        }
        scheduled = item
        lock.lock()
        // A pending lazy compaction reads the latest snapshot after this append; an eager compaction captured an older snapshot.
        if case .lazy = pendingCompact {
            lock.unlock()
            return
        }
        let old = pendingAppendWork
        pendingOps.append(contentsOf: ops)
        pendingAppendMakeSnapshot = makeSnapshot
        pendingAppendWork = item
        lock.unlock()
        old?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func compact(delay: TimeInterval = 0.4, makeSnapshot: @escaping () -> Snapshot?) {
        weak var scheduled: DispatchWorkItem?
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let current = self.pendingCompact, current.work === scheduled else {
                self.lock.unlock()
                return
            }
            self.pendingCompact = nil
            self.lock.unlock()
            if case .lazy(_, let make) = current, let snapshot = make() {
                persistenceQueue.async { [weak self] in _ = self?.writeCompacted(snapshot) }
            }
        }
        scheduled = item
        lock.lock()
        let oldAppend = pendingAppendWork
        let oldCompact = pendingCompact
        pendingAppendWork = nil
        pendingAppendMakeSnapshot = nil
        pendingOps.removeAll(keepingCapacity: false)
        pendingCompact = .lazy(work: item, make: makeSnapshot)
        lock.unlock()
        oldAppend?.cancel()
        oldCompact?.work.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func compact(_ snapshot: Snapshot, delay: TimeInterval = 0) {
        weak var scheduled: DispatchWorkItem?
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard let current = self.pendingCompact, current.work === scheduled else {
                self.lock.unlock()
                return
            }
            self.pendingCompact = nil
            self.lock.unlock()
            if case .eager(_, let value) = current {
                _ = self.writeCompacted(value)
            }
        }
        scheduled = item
        lock.lock()
        let oldAppend = pendingAppendWork
        let oldCompact = pendingCompact
        pendingAppendWork = nil
        pendingAppendMakeSnapshot = nil
        pendingOps.removeAll(keepingCapacity: false)
        pendingCompact = .eager(work: item, snapshot: snapshot)
        lock.unlock()
        oldAppend?.cancel()
        oldCompact?.work.cancel()
        if delay <= 0 {
            persistenceQueue.async(execute: item)
        } else {
            persistenceQueue.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    @discardableResult
    func saveNow(_ snapshot: Snapshot) -> Bool {
        lock.lock()
        let oldAppend = pendingAppendWork
        let oldCompact = pendingCompact
        pendingAppendWork = nil
        pendingAppendMakeSnapshot = nil
        pendingOps.removeAll(keepingCapacity: false)
        pendingCompact = nil
        lock.unlock()
        oldAppend?.cancel()
        oldCompact?.work.cancel()
        return persistenceQueue.sync { writeCompacted(snapshot) }
    }

    func flush() {
        lock.lock()
        let compact = pendingCompact
        pendingCompact = nil
        let appendWork = pendingAppendWork
        lock.unlock()
        compact?.work.cancel()
        appendWork?.cancel()

        if let compact {
            switch compact {
            case .eager(_, let value):
                persistenceQueue.sync { _ = writeCompacted(value) }
            case .lazy(_, let make):
                if let built = make() {
                    persistenceQueue.sync { _ = writeCompacted(built) }
                }
            }
        }
        drainPendingAppend(matching: nil, sync: true)
        persistenceQueue.sync {}
        compactIfFallbackPending(sync: true)
    }

    private func drainPendingAppend(matching scheduled: DispatchWorkItem?, sync: Bool) {
        lock.lock()
        if let scheduled, pendingAppendWork !== scheduled {
            lock.unlock()
            return
        }
        guard !pendingOps.isEmpty else {
            pendingAppendWork = nil
            pendingAppendMakeSnapshot = nil
            lock.unlock()
            return
        }
        let ops = pendingOps
        let makeSnapshot = pendingAppendMakeSnapshot
        let shouldCompact = needsFallbackCompaction
            || (journalOps + ops.count) >= compactThresholdOps
            || journalBytes >= compactThresholdBytes
        pendingOps.removeAll(keepingCapacity: false)
        pendingAppendWork = nil
        pendingAppendMakeSnapshot = nil
        lock.unlock()

        if shouldCompact, let snapshot = makeSnapshot?() {
            if sync {
                persistenceQueue.sync { _ = writeCompacted(snapshot) }
            } else {
                persistenceQueue.async { [weak self] in _ = self?.writeCompacted(snapshot) }
            }
            return
        }
        if sync {
            let ok = persistenceQueue.sync { writeJournalOps(ops, makeSnapshot: makeSnapshot) }
            if !ok, let snapshot = makeSnapshot?() {
                persistenceQueue.sync { _ = writeCompacted(snapshot) }
            }
        } else {
            persistenceQueue.async { [weak self] in
                guard let self else { return }
                if !self.writeJournalOps(ops, makeSnapshot: makeSnapshot) {
                    DispatchQueue.main.async { [weak self] in
                        self?.compactIfFallbackPending(sync: false)
                    }
                }
            }
        }
    }

    private func compactIfFallbackPending(sync: Bool) {
        lock.lock()
        guard needsFallbackCompaction, let makeSnapshot = fallbackMakeSnapshot else {
            lock.unlock()
            return
        }
        let oldAppend = pendingAppendWork
        pendingAppendWork = nil
        pendingAppendMakeSnapshot = nil
        pendingOps.removeAll(keepingCapacity: false)
        lock.unlock()
        oldAppend?.cancel()
        guard let snapshot = makeSnapshot() else { return }
        if sync {
            persistenceQueue.sync { _ = writeCompacted(snapshot) }
        } else {
            persistenceQueue.async { [weak self] in _ = self?.writeCompacted(snapshot) }
        }
    }

    private func writeJournalOps(_ ops: [Op], makeSnapshot: (() -> Snapshot?)?) -> Bool {
        let started = Perf.now()
        defer { Perf.time(.jsonSave, ms: Perf.ms(since: started)) }
        let payload: Data
        do {
            payload = try NDJSONJournal.encode(ops, encoder: encoder)
        } catch {
            CraLog.fault("\(journalURL.lastPathComponent) append encoding failed: \(error)")
            markFallbackCompaction(makeSnapshot)
            return false
        }
        guard !payload.isEmpty else { return true }
        guard NDJSONJournal.appendBytes(payload, to: journalURL) else {
            CraLog.fault("\(journalURL.lastPathComponent) append failed, compacting base file: errno \(errno)")
            markFallbackCompaction(makeSnapshot)
            return false
        }
        lock.lock()
        journalOps += ops.count
        journalBytes += payload.count
        lock.unlock()
        Perf.count(.fileSaved, journalURL.lastPathComponent)
        return true
    }

    private func markFallbackCompaction(_ makeSnapshot: (() -> Snapshot?)?) {
        lock.lock()
        needsFallbackCompaction = true
        if let makeSnapshot { fallbackMakeSnapshot = makeSnapshot }
        lock.unlock()
    }

    @discardableResult
    private func writeCompacted(_ snapshot: Snapshot) -> Bool {
        let ok = base.writeOnPersistenceQueue(snapshot)
        if ok {
            try? FileManager.default.removeItem(at: journalURL)
            lock.lock()
            journalOps = 0
            journalBytes = 0
            needsFallbackCompaction = false
            fallbackMakeSnapshot = nil
            lock.unlock()
        }
        return ok
    }
}
