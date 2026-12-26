import Foundation

public extension SidebarDocument {
    /// Validate the saved forest before offering to walk it. Missing, duplicate or cyclic links
    /// must not be interpreted as a complete backup, even when the JSON itself decoded.
    /// What an ordinary launch puts right is no reason to refuse one: a space order that names a space since gone
    /// (`BlankWindow.spaceOrder`), or a file from before each space had its own favorites.
    /// `deletedProfiles`: folders of the profiles deleted since, which a backup must not bring back. One without a folder
    /// is a profile no page was opened in yet, or another Mac's.
    func canRecover(deletedProfiles: Set<String>) -> Bool {
        let ordered = BlankWindow.spaceOrder(saved: spaceOrder, spaces: spaces)
        let spaceIDs = Set(spaces.map(\.id))
        let knownProfiles = profiles ?? []
        let ids = Set(knownProfiles.map(\.id))
        guard version == 1, !ordered.isEmpty, Set(spaceOrder).count == spaceOrder.count, spaceIDs.count == spaces.count,
              ids.count == knownProfiles.count, spaces.compactMap(\.profileID).allSatisfy(ids.contains),
              !knownProfiles.contains(where: { deletedProfiles.contains($0.directoryName) }) else { return false }
        var byID: [UUID: SidebarItem] = [:]
        for item in items {
            guard byID.updateValue(item, forKey: item.id) == nil else { return false }
        }
        for space in spaces {
            guard byID[space.pinnedContainerID]?.container == .pinned(spaceID: space.id),
                  byID[space.todayContainerID]?.container == .today(spaceID: space.id) else { return false }
            if let favorites = byID[space.favoritesContainerID] {
                guard case .favorites = favorites.container else { return false }
            }
        }
        var pending = items.filter { $0.parentID == nil }
        guard pending.allSatisfy({ $0.container != nil }) else { return false }
        var visited = Set<UUID>()
        while let item = pending.popLast() {
            guard visited.insert(item.id).inserted else { return false }
            for id in item.children {
                guard let child = byID[id], child.parentID == item.id else { return false }
                pending.append(child)
            }
        }
        return visited.count == items.count
    }
}
