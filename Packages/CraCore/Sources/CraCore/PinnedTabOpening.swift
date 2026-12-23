import Foundation

/// Opening copies of saved pinned pages never changes the pins or reuses a browsing tab.
public enum PinnedTabOpening {
    public static func isInPinned(_ id: UUID, item: (UUID) -> SidebarItem?) -> Bool {
        var current: UUID? = id
        var seen = Set<UUID>()
        while let id = current, seen.insert(id).inserted, let node = item(id) {
            if let container = node.container {
                if case .pinned = container { return true }
                return false
            }
            current = node.parentID
        }
        return false
    }

    public static func todayURL(for id: UUID, enabled: Bool, modified: Bool = false,
                                item: (UUID) -> SidebarItem?) -> String? {
        guard enabled, !modified, isInPinned(id, item: item), let tab = item(id)?.tab,
              !tab.savedURL.isEmpty else { return nil }
        return tab.savedURL
    }

    /// Depth-first in sidebar order, including nested folders and split panes, without deduplicating URLs.
    public static func folderTabs(_ id: UUID, item: (UUID) -> SidebarItem?) -> [SidebarItem] {
        guard item(id)?.isFolder == true, isInPinned(id, item: item) else { return [] }
        var seen = Set<UUID>()
        func visit(_ id: UUID) -> [SidebarItem] {
            guard seen.insert(id).inserted, let node = item(id) else { return [] }
            if let tab = node.tab { return tab.savedURL.isEmpty ? [] : [node] }
            return node.children.flatMap(visit)
        }
        return visit(id)
    }
}
