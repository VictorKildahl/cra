import Foundation

/// Each tab's saved back and forward list (PageHistory, GitHub #273), one file a tab in the data
/// folder's PageHistory/, so a navigation rewrites only its own tab's file, not sidebar.json.
/// Incognito pages never get one.
@MainActor
final class PageHistoryStore {
    static let shared = PageHistoryStore()
    static let folder = "PageHistory"
    private var files: [UUID: JSONStore<PageHistory>] = [:]
    /// What was saved this run, ahead of the debounced write.
    private var latest: [UUID: PageHistory] = [:]

    init() {
        try? FileManager.default.createDirectory(at: AppPaths.file(Self.folder), withIntermediateDirectories: true)
    }

    private func file(_ id: UUID) -> JSONStore<PageHistory> {
        if let f = files[id] { return f }
        let f = JSONStore<PageHistory>("\(Self.folder)/\(id.uuidString).json", prettyPrinted: false)
        files[id] = f
        return f
    }

    func load(_ id: UUID) -> PageHistory? {
        if let h = latest[id] { return h }
        guard FileManager.default.fileExists(atPath: file(id).url.path) else { return nil }
        let h = file(id).load { PageHistory(engine: .chromium, url: "", state: Data(), savedAt: .distantPast) }
        guard !h.state.isEmpty else { return nil }
        latest[id] = h
        return h
    }

    func save(_ history: PageHistory, for id: UUID, now: Bool = false) {
        // Any frame's load ends in a save, mostly of the list as it was (#1383): nothing new to write, but a save `now`
        // (quit) still writes what waits out its delay.
        var unchanged = latest[id]
        unchanged?.savedAt = history.savedAt
        if unchanged == history {
            if now { file(id).flush() }
            return
        }
        latest[id] = history
        if now { file(id).saveNow(history) } else { file(id).save(history) }
    }

    /// Drops tab `id`'s list, its file and .bak, and any save still waiting to write it.
    func forget(_ id: UUID) {
        file(id).remove()
        files[id] = nil
        latest[id] = nil
    }

    /// Tab `id`'s page closed: its list is on disk, and `load` reads it back if the tab opens again. Each kept its list
    /// and its file's encoder in memory until Cra quit.
    func closed(_ id: UUID) {
        guard let f = files[id] else { latest[id] = nil; return }
        // Until it is written, the tab opening again (⇧⌘T) reads it from here.
        f.writeOut { [weak self] in
            // Opened again and saved again meanwhile: letting go of the file would drop that save.
            guard let self, files[id] === f, !f.isWaiting else { return }
            files[id] = nil
            latest[id] = nil
        }
    }

    /// Lists held in memory, for tests.
    var held: Int { max(files.count, latest.count) }

    /// Drops every file but `kept`'s (PageHistory.kept), with its .bak.
    func prune(keeping kept: Set<UUID>) {
        let dir = AppPaths.file(Self.folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names {
            let base = name.replacingOccurrences(of: ".json.bak", with: "").replacingOccurrences(of: ".json", with: "")
            guard let id = UUID(uuidString: base), !kept.contains(id) else { continue }
            files[id] = nil
            latest[id] = nil
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    /// Runs launch pruning off the main thread without blocking first paint.
    func pruneAsync(keeping kept: Set<UUID>, completion: (@MainActor () -> Void)? = nil) {
        let dir = AppPaths.file(Self.folder)
        DispatchQueue.global(qos: .utility).async {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            var removed: [UUID] = []
            for name in names {
                let base = name.replacingOccurrences(of: ".json.bak", with: "").replacingOccurrences(of: ".json", with: "")
                guard let id = UUID(uuidString: base), !kept.contains(id) else { continue }
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
                removed.append(id)
            }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    if let self {
                        for id in removed {
                            self.files[id] = nil
                            self.latest[id] = nil
                        }
                    }
                    completion?()
                }
            }
        }
    }
}
