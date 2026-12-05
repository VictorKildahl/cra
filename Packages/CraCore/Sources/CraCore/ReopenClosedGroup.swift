import Foundation

/// ⇧⌘T and ⌘Z after a group's header ✕ (a ⌘-click group's or a Tidy Tabs group's, Discussion #1104) or Delete Folder:
/// one press builds the group again as it was, in its place, with its tabs, as Dia and Chrome bring back a closed group.
/// The ✕ archives the tabs one at a time and the group goes with them, so without a record ⇧⌘T brought back one tab at a
/// time, at the top of Today or the end of Pinned, and the group's name, icon, kind and place were gone. After Delete
/// Folder on a folder, ⇧⌘T does what Arc 1.176.1 does instead: the folder first, then its tabs one per press (`next`).
/// A ⌘-click group that went at one tab when its other tab closed comes back the same way, with both (`goingWith`).
///
/// The record is read before the first tab goes and kept in memory only (SidebarStore.closedGroups, `Records`), so the
/// Archive's entries keep the shape they are saved in; after a relaunch ⇧⌘T brings the tabs back one at a time, as before.
public enum ReopenClosedGroup {
    /// A group as its ✕ or Delete Folder found it.
    public struct Record: Equatable {
        /// The group, then every folder and split in it, each as it was: its id, name, icon and kind (a ⌘-click group with
        /// its source, a Tidy Tabs group), and its rows in order.
        public var frames: [SidebarItem]
        /// Its tabs, in sidebar order: the ones that go to the Archive.
        public var archived: [UUID]
        /// The rows that stayed in the sidebar, loose in the group's place: the other row of a ⌘-click group that went
        /// with a closed tab (`goingWith`).
        public var kept: [UUID]
        /// The folders in `frames` that were open.
        public var open: Set<UUID>
        /// The group's parent, and its index there.
        public var parent: UUID
        public var index: Int
        /// Whether the group was above the line, in Pinned: with its parent gone it comes back at the top of Pinned, not of
        /// Today.
        public var pinned: Bool
        /// Delete Folder on a folder: ⇧⌘T brings back its folders first and then its tabs one per press, and ⌘Z all at
        /// once (`next`). False after a header's ✕, and after Delete Folder on a Tidy Tabs or ⌘-click group, which cannot
        /// stand empty: one ⇧⌘T brings back all of it.
        public var foldersFirst: Bool

        public init(frames: [SidebarItem], archived: [UUID], kept: [UUID] = [], open: Set<UUID>, parent: UUID, index: Int,
                    pinned: Bool, foldersFirst: Bool = false) {
            self.frames = frames; self.archived = archived; self.kept = kept; self.open = open
            self.parent = parent; self.index = index; self.pinned = pinned; self.foldersFirst = foldersFirst
        }
    }

    /// What ⇧⌘T needs to build `group` again once its tabs are gone, read before the first one goes; `deleting` for Delete
    /// Folder (`Record.foldersFirst`). None for a folder in Favorites, a live folder, which fills itself from its service,
    /// and a group with no tab, which leaves nothing in the Archive for ⇧⌘T to take. A live folder inside the group is left
    /// out for the same reason.
    public static func closing(_ group: UUID, deleting: Bool = false, item: (UUID) -> SidebarItem?,
                               isOpen: (UUID) -> Bool) -> Record? {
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
        return Record(frames: frames, archived: tabs, open: open, parent: parent, index: index, pinned: pinned,
                      foldersFirst: deleting && !g.isTabGroup && !g.isLinkGroup)
    }

    /// What ⇧⌘T and ⌘Z need to build the ⌘-click group around `tab` again when the tab closes (its row's ✕, ⌘W, its menu)
    /// and the group goes at one row (`LinkGroupFolder.dissolves`), read before the tab goes: the group, the tab, and the
    /// row that then stays loose in the group's place (`Record.kept`). Without it ⇧⌘T brought back the tab alone at the
    /// top of Today, and the group was gone. None when `tab` is in no ⌘-click group, when the group keeps two rows, or
    /// when it is in Favorites, as for `closing`.
    public static func goingWith(_ tab: UUID, item: (UUID) -> SidebarItem?, isOpen: (UUID) -> Bool) -> Record? {
        guard let t = item(tab), t.isTab, let id = t.parentID, let group = item(id), group.isLinkGroup,
              let parent = group.parentID, let index = item(parent)?.children.firstIndex(of: id) else { return nil }
        let pinned: Bool
        switch section(of: group, item: item) {
        case .today?: pinned = false
        case .pinned?: pinned = true
        case .favorites?, nil: return nil
        }
        var left = group
        left.children.removeAll { $0 == tab }
        guard LinkGroupFolder.dissolves(left) else { return nil }
        return Record(frames: [group], archived: [tab], kept: left.children, open: isOpen(id) ? [id] : [], parent: parent,
                      index: index, pinned: pinned)
    }

    /// What ⇧⌘T and ⌘Z put back for a `Record`.
    public struct Reopened: Equatable {
        /// Each folder and split that comes back, the outer one first, with its parent and the rows that come back in it.
        public var frames: [SidebarItem]
        /// Each tab that comes back, and each kept row that goes back in (`Record.kept`), and the folder, split or parent
        /// it goes into.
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

    /// ⇧⌘T or ⌘Z on a tab of `closed`: the group again, with each of its tabs still in the Archive (`inArchive`) and each
    /// kept row still loose in the group's parent, in their order, the folders and splits inside it too. A ⌘-click group or
    /// a split left with fewer than two rows does not come back and its row takes its place, as either goes at one row
    /// (`LinkGroupFolder.dissolves`). The group goes back at its place in its parent, or at the place a shorter list still
    /// has, while that parent is still in the space the tab goes back to (`inSpace`); else at the top of that space's
    /// Today, `today`, or of its Pinned, `pinned`, for a group that was there, and a kept row stays where it is. None while
    /// one of the folders or splits is in the sidebar again: the tab then goes back alone.
    public static func reopened(_ closed: Record, today: UUID, pinned: UUID, item: (UUID) -> SidebarItem?,
                                inSpace: (UUID) -> Bool, inArchive: (UUID) -> Bool) -> Reopened? {
        guard let outer = closed.frames.first, !closed.frames.contains(where: { item($0.id) != nil }) else { return nil }
        let home = closed.pinned ? pinned : today
        let inPlace = item(closed.parent).map { $0.id == home || inSpace($0.id) } ?? false
        let frames = Dictionary(closed.frames.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let archived = Set(closed.archived)
        let kept = Set(closed.kept.filter { inPlace && item($0)?.parentID == closed.parent })
        var built: [SidebarItem] = [], rows: [UUID: UUID] = [:]
        // The rows that stand for `id` in its parent: itself when it comes back, or what a ⌘-click group or split that does
        // not come back held.
        func back(_ id: UUID, depth: Int) -> [UUID] {
            if archived.contains(id) { return inArchive(id) ? [id] : [] }
            if kept.contains(id) { return [id] }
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
        // The kept rows leave the parent before the group goes back in, so its place counts without them.
        let count = inPlace ? (item(parent)?.children.filter { !kept.contains($0) }.count ?? 0) : 0
        return Reopened(frames: groups, rows: rows.filter { !ids.contains($0.key) }, top: top, parent: parent,
                        index: inPlace ? min(max(0, closed.index), count) : 0)
    }

    /// What one press brings back of `closed` for `tab`, the tab of it that ⇧⌘T or ⌘Z (`undo`) takes from the Archive.
    /// After a header's ✕, and on ⌘Z while none of it is back, all of it at once (`reopened`). After Delete Folder on a
    /// folder (`foldersFirst`), ⇧⌘T does what Arc 1.176.1 does (Victor's review of #1207): the first press brings back
    /// the folder and the folders in it, open or closed as they were, and no tab (`rows` is empty, and `tab` stays in the
    /// Archive); each later press brings back one row into its folder (`row`). ⌘Z does the same once the folders are
    /// back. None while a ✕'s group is back already: the tab then goes back alone.
    public static func next(_ closed: Record, tab: UUID, undo: Bool, today: UUID, pinned: UUID, item: (UUID) -> SidebarItem?,
                            inSpace: (UUID) -> Bool, inArchive: (UUID) -> Bool) -> Reopened? {
        guard closed.frames.contains(where: { item($0.id) != nil }) else {
            let all = undo || !closed.foldersFirst
            return reopened(closed, today: today, pinned: pinned, item: item, inSpace: inSpace, inArchive: { all && inArchive($0) })
        }
        guard closed.foldersFirst else { return nil }
        return row(of: tab, in: closed, today: today, pinned: pinned, item: item, inSpace: inSpace, inArchive: inArchive)
    }

    /// Delete Folder's later presses: the row `tab` was in comes back into its folder, right after the nearest row before
    /// it there that is back, else first. The row is the tab, or the split or ⌘-click group it was in with every row of it
    /// still in the Archive: either stands only with two, so the first press brought it back with none, and it comes back
    /// as one row, as the sidebar shows it, or as `tab` alone when no other row of it is left. None when that folder is not in the
    /// sidebar, or not in the space the tab goes back to: the tab then goes back alone.
    private static func row(of tab: UUID, in closed: Record, today: UUID, pinned: UUID, item: (UUID) -> SidebarItem?,
                            inSpace: (UUID) -> Bool, inArchive: (UUID) -> Bool) -> Reopened? {
        guard let holder = closed.frames.first(where: { $0.children.contains(tab) }) else { return nil }
        // A split or a ⌘-click group stands only with two rows (LinkGroupFolder.dissolves), so the first press brought
        // neither back: it comes back as one row, with every row of it still in the Archive (Greptile on #1207).
        let whole = holder.isSplit || holder.isLinkGroup
        let row = whole ? holder.id : tab
        guard let folder = whole ? holder.parentID : holder.id,
              let rows = closed.frames.first(where: { $0.id == folder })?.children, let at = rows.firstIndex(of: row),
              let now = item(folder), inSpace(folder) else { return nil }
        let index = rows[..<at].reversed().lazy.compactMap { now.children.firstIndex(of: $0) }.first.map { $0 + 1 } ?? 0
        guard whole else { return Reopened(frames: [], rows: [tab: folder], top: [tab], parent: folder, index: index) }
        let inside = closed.frames.filter { $0.id == holder.id || $0.parentID == holder.id }
        let one = Record(frames: inside, archived: closed.archived, open: closed.open, parent: folder, index: index,
                         pinned: closed.pinned)
        return reopened(one, today: today, pinned: pinned, item: item, inSpace: inSpace, inArchive: inArchive)
    }

    /// The records SidebarStore keeps, newest first: the newest 50, as closedPinnedTabs keeps.
    public struct Records {
        public private(set) var all: [Record] = []

        public init() {}

        /// A header's ✕ or Delete Folder is about to archive the tabs of `record`'s group, or a ⌘-click group went with a
        /// closed tab (`goingWith`). The ✕ closes its group's tabs one at a time, so a ⌘-click group goes at the first of
        /// them: the ✕'s record brings all of it back, and none is kept for that tab alone.
        public mutating func keep(_ record: Record) {
            let byTheX = all.contains { r in !r.foldersFirst && record.archived.allSatisfy(r.archived.contains) }
            if !record.kept.isEmpty, byTheX { return }
            all.insert(record, at: 0)
            if all.count > 50 { all.removeLast(all.count - 50) }
        }

        /// A page's "Leave site?" Cancel kept `tab` open (Greptile on #1207): the ✕ that was closing it did not close its
        /// group, so its record goes, and the tabs that did close come back one at a time, as tabs closed alone do. Without
        /// this, closing the rest of the group one by one later let one ⇧⌘T build all of it again. Delete Folder asks no
        /// page, so its record stays when a tab that is back from it is kept open later.
        public mutating func canceled(_ tab: UUID) {
            all.removeAll { !$0.foldersFirst && $0.archived.contains(tab) }
        }

        /// ⇧⌘T or ⌘Z (`undo`) takes `tab` from the Archive `inPlace`: what `next` brings back of the newest record that holds
        /// `tab`, and which of its folders were open. Nil for the tab alone: no record holds it, or the Library or the
        /// command bar (not `inPlace`) restores it. The record ends then, and once all of its group is back; a Delete
        /// Folder record stays for the next press while a tab of it is still in the Archive (`inArchive`, `tab` in it).
        public mutating func reopening(_ tab: UUID, inPlace: Bool, undo: Bool, today: UUID, pinned: UUID,
                                       item: (UUID) -> SidebarItem?, inSpace: (UUID) -> Bool,
                                       inArchive: (UUID) -> Bool) -> (back: Reopened, open: Set<UUID>)? {
            guard let i = all.firstIndex(where: { $0.archived.contains(tab) }) else { return nil }
            let closed = all[i]
            let back = inPlace ? ReopenClosedGroup.next(closed, tab: tab, undo: undo, today: today, pinned: pinned, item: item,
                                                        inSpace: inSpace, inArchive: inArchive) : nil
            let left = closed.archived.contains { inArchive($0) && back?.rows[$0] == nil }
            if back == nil || !closed.foldersFirst || !left { all.remove(at: i) }
            return back.map { ($0, closed.open) }
        }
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
