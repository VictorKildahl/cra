import CraEngine
import CraCore
import Foundation

/// Keeps the sidebar in every Chromium profile's bookmarks (SidebarBookmarks in CraCore; @rei_notion on X, 18 Dec 2026),
/// so chrome://bookmarks lists the spaces' folders and pinned tabs and its Export writes them. Default and every tab
/// container's folder (#1535: Default's tabs in a cookie jar of their own) get Default's spaces, a profile its own.
/// Sent once Chromium is ready, a second after the sidebar changes, and on each minute's pass (a page's new title
/// changes a pinned tab without telling the store's listeners); a profile is sent only a tree it doesn't have yet.
@MainActor
final class SidebarBookmarksMirror {
    /// Changes that come together (a drag, an import) go as one.
    static let delay: TimeInterval = 1

    private let store: SidebarStore
    private var ready = false
    private var scheduled = false
    private var lastKey: SidebarStore.DocumentKey?
    private var lastLocked: Set<UUID> = []
    /// What each profile folder was sent, "" for Default.
    private var sent: [String: [SidebarBookmarks.Node]] = [:]

    init(store: SidebarStore) {
        self.store = store
        store.onChange.append { [weak self] in self?.schedule() }
    }

    /// Only the Chromium engine has the bookmarks.
    static var available: Bool {
        CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setSidebarBookmarks(_:profilePath:)))
    }

    /// Chromium is up: every profile gets its tree, one that loads later as it loads.
    func engineReady() {
        ready = true
        lastKey = nil
        push()
    }

    func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay) { [weak self] in
            self?.scheduled = false
            self?.push()
        }
    }

    func push() {
        guard ready, Self.available else { return }
        let key = store.documentKey
        // A locked space's folder leaves the bookmarks until it opens (#929): extensions and chrome://bookmarks read them.
        let locked = Set(store.spaces.keys.filter { store.isLocked(space: $0) })
        guard key != lastKey || locked != lastLocked else { return }
        lastKey = key
        lastLocked = locked
        let containers = store.containerFolders.map { AppPaths.chromiumCache.appendingPathComponent($0, isDirectory: true).path }
        for tree in SidebarBookmarks.trees(store.document, hiding: locked) {
            let paths: [String?]
            if let id = tree.profileID {
                guard let path = store.profilePath(profile: id) else { continue }
                paths = [path]
            } else {
                paths = [nil] + containers
            }
            for path in paths where sent[path ?? ""] != tree.folders {
                sent[path ?? ""] = tree.folders
                CraEngineRuntime.setSidebarBookmarks(SidebarBookmarks.plist(tree.folders), profilePath: path)
            }
        }
    }
}
