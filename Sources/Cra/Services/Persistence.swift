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
        // Finder launches have no shell environment. The dev bundle must still stay
        // out of the signed application's profile when opened directly.
        let folder = Bundle.main.bundleIdentifier == "dk.kildahl.cra.dev" ? "CraDev" : "Cra"
        let custom = ProcessInfo.processInfo.environment["CRA_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        return custom.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
final class JSONStore<T: Codable> {
    let url: URL
    private var pending: DispatchWorkItem?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(_ name: String) { url = AppPaths.file(name) }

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
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.write(value) }
        pending = item
        persistenceQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Writes before returning (quit, launch-time bookkeeping), after any write in flight.
    @discardableResult
    func saveNow(_ value: T) -> Bool {
        pending?.cancel()
        pending = nil
        return persistenceQueue.sync { write(value) }
    }

    /// Deletes the file and its .bak, after any write in flight; a save still waiting out its delay never writes.
    func remove() {
        pending?.cancel()
        pending = nil
        let url = url
        persistenceQueue.async {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("bak"))
        }
    }

    /// Writes a save still waiting out its delay now, after any write in flight, as saveNow does: a test that reads the
    /// file next, as a relaunch would, waits for nothing.
    func flush() {
        guard let item = pending else { return }
        pending = nil
        // On the queue the timer can't run it in between, and cancelled it never runs again.
        persistenceQueue.sync {
            item.perform()
            item.cancel()
        }
    }

    /// Writes `data` over the file at `url` atomically, the copy it replaces kept as `<name>.bak`. Every save does,
    /// and sync when it writes an easel's file.
    static func replace(_ url: URL, with data: Data) throws {
        let fm = FileManager.default
        let bak = url.appendingPathExtension("bak")
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        try data.write(to: url, options: .atomic)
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
