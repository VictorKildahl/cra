import Foundation

/// ⇧⌘T and ⌘Z after a group's header ✕ (a ⌘-click group's or a Tidy Tabs group's, Discussion #1104) or Delete Folder:
/// one press builds the group again as it was, in its place, with its tabs, as Dia and Chrome bring back a closed group.
/// The ✕ archives the tabs one at a time and the group goes with them, so without a record ⇧⌘T brought back one tab at a
/// time, at the top of Today or the end of Pinned, and the group's name, icon, kind and place were gone.
///
/// The record is read before the first tab goes and kept in memory only (SidebarStore.closedGroups), so the Archive's
/// entries keep the shape they are saved in; after a relaunch ⇧⌘T brings the tabs back one at a time, as before.
public enum ReopenClosedGroup {
    /// A group as its ✕ or Delete Folder found it.
    public struct Record: Equatable {
        /// The group, then every folder and split in it, each as it was: its id, name, icon and kind (a ⌘-click group with
        /// its source, a Tidy Tabs group), and its rows in order.
        public var frames: [SidebarItem]
        /// Its tabs, in sidebar order: the ones that go to the Archive.
        public var archived: [UUID]
        /// The folders in `frames` that were open.
        public var open: Set<UUID>
        /// The group's parent, and its index there.
        public var parent: UUID
        public var index: Int
        /// Whether the group was above the line, in Pinned: with its parent gone it comes back at the top of Pinned, not of
        /// Today.
        public var pinned: Bool

        public init(frames: [SidebarItem], archived: [UUID], open: Set<UUID>, parent: UUID, index: Int, pinned: Bool) {
            self.frames = frames; self.archived = archived; self.open = open
            self.parent = parent; self.index = index; self.pinned = pinned
        }
    }

    /// What ⇧⌘T needs to build `group` again once its tabs are gone, read before the first one goes. None for a folder in
    /// Favorites, a live folder, which fills itself from its service, and a group with no tab, which leaves nothing in the
    /// Archive for ⇧⌘T to take. A live folder inside the group is left out for the same reason.
    public static func closing(_ group: UUID, item: (UUID) -> SidebarItem?, isOpen: (UUID) -> Bool) -> Record? {
        guard let g = item(group), g.isFolder, !g.isLiveFolder, let parent = g.parentID,
              let index = item(parent)?.children.firstIndex(of: group) else { return nil }
        let pinned: Bool
        switch section(of: g, item: item) {
        case .today?: pinned = false
        case .pinned?: pinned = true
        case .favorites?, nil: return nil
        }
        var frames: [SidebarItem] = [], tabs: [UUID] = []
        func walk(_ it: SidebarItem, depth: Int) {
            if it.isTab { tabs.append(it.id); return }
            guard depth < 64, it.isSplit || (it.isFolder && !it.isLiveFolder) else { return }
            frames.append(it)
            for c in it.children { if let child = item(c) { walk(child, depth: depth + 1) } }
        }
        walk(g, depth: 0)
        guard !tabs.isEmpty else { return nil }
        let open = Set(frames.filter { $0.isFolder && isOpen($0.id) }.map(\.id))
        return Record(frames: frames, archived: tabs, open: open, parent: parent, index: index, pinned: pinned)
    }

    /// What ⇧⌘T and ⌘Z put back for a `Record`.
    public struct Reopened: Equatable {
        /// Each folder and split that comes back, the outer one first, with its parent and the rows that come back in it.
        public var frames: [SidebarItem]
        /// Each tab that comes back, and the folder, split or parent it goes into.
        public var rows: [UUID: UUID]
        /// What goes in at `index` among `parent`'s children: the group, or the row of a ⌘-click group or a split that
        /// comes back with fewer than two.
        public var top: [UUID]
        public var parent: UUID
        public var index: Int

        public init(frames: [SidebarItem], rows: [UUID: UUID], top: [UUID], parent: UUID, index: Int) {
            self.frames = frames; self.rows = rows; self.top = top; self.parent = parent; self.index = index
        }
    }

    /// ⇧⌘T or ⌘Z on a tab of `closed`: the group again, with each of its tabs still in the Archive (`inArchive`) in their
    /// order, the folders and splits inside it too. A ⌘-click group or a split left with fewer than two rows does not come
    /// back and its row takes its place, as either goes at one row (`LinkGroupFolder.dissolves`). The group goes back at
    /// its place in its parent, or at the place a shorter list still has, while that parent is still in the space the tab
    /// goes back to (`inSpace`); else at the top of that space's Today, `today`, or of its Pinned, `pinned`, for a group
    /// that was there. None while one of the folders or splits is in the sidebar again: the tab then goes back alone.
    public static func reopened(_ closed: Record, today: UUID, pinned: UUID, item: (UUID) -> SidebarItem?,
                                inSpace: (UUID) -> Bool, inArchive: (UUID) -> Bool) -> Reopened? {
        guard let outer = closed.frames.first, !closed.frames.contains(where: { item($0.id) != nil }) else { return nil }
        let home = closed.pinned ? pinned : today
        let inPlace = item(closed.parent).map { $0.id == home || inSpace($0.id) } ?? false
        let frames = Dictionary(closed.frames.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let archived = Set(closed.archived)
        var built: [SidebarItem] = [], rows: [UUID: UUID] = [:]
        // The rows that stand for `id` in its parent: itself when it comes back, or what a ⌘-click group or split that does
        // not come back held.
        func back(_ id: UUID, depth: Int) -> [UUID] {
            if archived.contains(id) { return inArchive(id) ? [id] : [] }
            guard depth < 64, var f = frames[id] else { return [] }
            let inside = f.children.flatMap { back($0, depth: depth + 1) }
            if (f.isSplit || f.isLinkGroup) && inside.count < 2 { return inside }
            for r in inside { rows[r] = id }
            f.children = inside
            if var s = f.split {
                s.widthFactors = s.widthFactors.filter { inside.contains($0.key) }
                if s.focusTabID.map(inside.contains) != true { s.focusTabID = inside.first }
                f.data = .split(s)
            }
            built.append(f)
            return [id]
        }
        let top = back(outer.id, depth: 0)
        guard !top.isEmpty else { return nil }
        let parent = inPlace ? closed.parent : home
        for r in top { rows[r] = parent }
        let groups = built.reversed().map { f in
            var f = f
            f.parentID = rows[f.id]
            return f
        }
        let ids = Set(groups.map(\.id))
        let count = inPlace ? (item(parent)?.children.count ?? 0) : 0
        return Reopened(frames: groups, rows: rows.filter { !ids.contains($0.key) }, top: top, parent: parent,
                        index: inPlace ? min(max(0, closed.index), count) : 0)
    }

    /// The list `start` is in, at any depth: Today below the line, Pinned or Favorites above it.
    private static func section(of start: SidebarItem, item: (UUID) -> SidebarItem?) -> ContainerKind? {
        var around = start.parentID.flatMap(item)
        for _ in 0..<64 {
            guard let a = around else { return nil }
            if let section = a.container { return section }
            around = a.parentID.flatMap(item)
        }
        return nil
    }
}
