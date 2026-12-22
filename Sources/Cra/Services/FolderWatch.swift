import Foundation

/// Hears files come, go and be renamed at the top level of a few folders, as Arc's FileMonitor does for its Media page
/// (a vnode source on each folder). A burst of changes is told once, `delay` after its first, and a folder that is itself
/// moved or deleted is let go of, to be watched again by the next `watch`. A file changed where it is isn't heard.
@MainActor
final class FolderWatch {
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var pending: ScheduledWork?
    private let scheduler: Scheduler
    private let delay: TimeInterval
    private let changed: @MainActor () -> Void

    init(delay: TimeInterval = 0.3, scheduler: Scheduler, changed: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.scheduler = scheduler
        self.changed = changed
    }

    /// The folders watched now.
    var watched: Set<String> { Set(sources.keys) }

    /// Watches these folders and no others. True when one is new here: what it held may have changed since it was read.
    @discardableResult
    func watch(_ folders: Set<String>) -> Bool {
        for (path, source) in sources where !folders.contains(path) {
            source.cancel()
            sources[path] = nil
        }
        if folders.isEmpty {
            pending?.cancel()
            pending = nil
        }
        var added = false
        for path in folders where sources[path] == nil {
            // One macOS doesn't let Cra read, or that isn't there: the page shows nothing from it either.
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self, weak source] in
                MainActor.assumeIsolated {
                    guard let self, let source else { return }
                    self.heard(path, gone: !source.data.isDisjoint(with: [.rename, .delete]))
                }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources[path] = source
            added = true
        }
        return added
    }

    private func heard(_ path: String, gone: Bool) {
        if gone {
            sources[path]?.cancel()
            sources[path] = nil
        }
        // Not put off by later changes: a long copy into the folder would keep its files off the page until it ended.
        guard pending == nil else { return }
        pending = scheduler.after(delay) { [weak self] in
            self?.pending = nil
            self?.changed()
        }
    }
}
