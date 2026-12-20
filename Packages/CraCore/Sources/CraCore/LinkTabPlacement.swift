import Foundation

/// Where a tab a link opens goes in the sidebar, next to the tab it came from.
///
/// Arc puts a link's tab below its source tab in Today, after the source's list. Cra did that for "Open Link in New
/// Tab", but a ⌘-click or middle click on the engine went to the top of Today with every other new tab.
/// Settings ▸ Links ▸ "Open background tabs below the current tab" (GitHub #532), on by default as Arc has no such
/// setting, sends those below the source too, in the order they were opened; off, they go where new tabs go.
public enum LinkTabPlacement {
    /// A place in the sidebar: `index` among `parent`'s children.
    public struct Slot: Equatable {
        public let parent: UUID
        public let index: Int
        public init(parent: UUID, index: Int) {
            self.parent = parent
            self.index = index
        }
    }

    /// The slot below `source` for a tab a link in it opened, or nil when the tab goes where new tabs
    /// go (`newTabsAtTop`). A live folder fills itself. A pinned tab's or a favorite's links open in
    /// Today, the space's (`today`): the first where new tabs go, each later one after its list there
    /// while that list is still where new tabs go (`listWhereNewTabsGo`), as Arc 1.177.0 lines them up.
    /// Without `today` they all go where new tabs go.
    ///
    /// A tab in a split gets the slot below the split, never a pane of it. With `afterEarlierLinks` the
    /// slot goes after `source`'s list (`afterList`), so its ⌘-clicks read in the order they were clicked
    /// and each tab's links line up below it, as in Arc and Dia; without it each new tab goes straight
    /// under `source`.
    public static func belowSource(_ source: UUID, afterEarlierLinks: Bool, today: UUID? = nil, newTabsAtTop: Bool = true,
                                   item: (UUID) -> SidebarItem?) -> Slot? {
        guard let tab = item(source), tab.isTab else { return nil }
        var anchor = tab
        if let p = anchor.parentID, let split = item(p), split.isSplit { anchor = split }
        guard let parentID = anchor.parentID, let parent = item(parentID),
              let at = parent.children.firstIndex(of: anchor.id) else { return nil }
        // Up to the root: Today, outside any live folder, or Pinned or Favorites, whose links line up in `today`.
        var cur: SidebarItem? = parent, hops = 0
        while let c = cur, hops < 64 {
            if c.isLiveFolder { return nil }
            if let kind = c.container {
                guard case .today = kind else {
                    guard afterEarlierLinks, let today, let index = listWhereNewTabsGo(
                        of: listRoots(of: anchor), in: today, atTop: newTabsAtTop, item: item) else { return nil }
                    return Slot(parent: today, index: index)
                }
                break
            }
            cur = c.parentID.flatMap(item)
            hops += 1
        }
        guard cur?.container != nil else { return nil }
        let index = afterEarlierLinks ? afterList(of: listRoots(of: anchor), in: parent, from: at + 1, item: item) : at + 1
        return Slot(parent: parentID, index: index)
    }

    /// The first index at or after `start` among `parent`'s children past the list of the tabs in `list`. A row is in the
    /// list when a tab of it was opened by a tab in the list, and then its tabs are in the list too, so a list holds the
    /// tabs its tabs opened and the tabs those opened: Arc 1.177.0 and Dia 1.60.1 read A, 1, 1a, 1b, 2, 3 when A opens 1
    /// and 2, 1 opens 1a and 1b, and A opens 3. The first row that isn't in it ends the list. Before, a run of the tabs
    /// the source opened itself ended at 1a, so 3 went in above it. A row whose opener closed isn't in the list: with 1
    /// closed, A's next link goes right below A, above 1a and 1b, as Arc 1.177.0 puts it (Dia 1.60.1 puts it after 3).
    static func afterList(of list: Set<UUID>, in parent: SidebarItem, from start: Int, item: (UUID) -> SidebarItem?) -> Int {
        var list = list, index = start
        while index < parent.children.count, let row = item(parent.children[index]) {
            let tabs = listRoots(of: row)
            guard tabs.contains(where: { item($0)?.tab?.referrerID.map(list.contains) == true }) else { break }
            list.formUnion(tabs)
            index += 1
        }
        return index
    }

    /// Where the next link of `roots`, a pinned tab or a favorite (or a split's panes there), goes among `container`'s
    /// children: after the list of the newest row there that one of `roots` opened, so its later links line up as a Today
    /// tab's do. Nil when they opened none there: the first link goes where new tabs go. Newest by `createdAt`, the lower
    /// row on a tie (a relaunch reads times to the second), so a long-lived pinned tab's old list doesn't take this
    /// session's links: in its ⌘-click group, and in Today with new tabs at the bottom (`listWhereNewTabsGo`).
    static func listEnd(of roots: Set<UUID>, in container: UUID, item: (UUID) -> SidebarItem?) -> Int? {
        guard let parent = item(container) else { return nil }
        var newest: (index: Int, row: SidebarItem)?
        for (index, id) in parent.children.enumerated() {
            guard let row = item(id), listRoots(of: row).contains(where: { item($0)?.tab?.referrerID.map(roots.contains) == true })
            else { continue }
            if newest.map({ row.createdAt.isAtOrAfter($0.row.createdAt) }) ?? true { newest = (index, row) }
        }
        guard let newest else { return nil }
        return afterList(of: roots.union(listRoots(of: newest.row)), in: parent, from: newest.index + 1, item: item)
    }

    /// Where the next link of `roots`, a pinned tab or a favorite (or a split's panes there), goes in `today`: after their
    /// list while it is still where new tabs go, its first row at Today's top (`atTop`) or its last row at Today's end.
    /// Nil once a newer tab came in at that end, or when they opened none there: the link goes where new tabs go. Arc 1.177.0
    /// (14 Dec 2026): a pinned A ⌘-clicks 1, the new tabs X, Y and Z open above it, and A's next link reads 2, Z, Y, X, 1;
    /// with nothing above 1 it reads 1, 2. Before, it went after the newest list anywhere in Today (`listEnd`), below them.
    static func listWhereNewTabsGo(of roots: Set<UUID>, in today: UUID, atTop: Bool, item: (UUID) -> SidebarItem?) -> Int? {
        guard let parent = item(today) else { return nil }
        if atTop {
            let end = afterList(of: roots, in: parent, from: 0, item: item)
            return end > 0 ? end : nil
        }
        guard let end = listEnd(of: roots, in: today, item: item), end == parent.children.count else { return nil }
        return end
    }

    /// The tabs of a row whose links make one list: a split's panes, else the row itself.
    static func listRoots(of row: SidebarItem) -> Set<UUID> { row.isSplit ? Set(row.children) : [row.id] }
    /// The slot in `source`'s Tidy Tabs group for a tab a link in it opened, where new tabs go in that group: its
    /// top (`atTop`, Settings' new tabs at the top) or its end. Nil when `source` (or the split it's a pane of)
    /// isn't in a group in Today. With "Open background tabs below the current tab" off, a link from a grouped tab
    /// went to the top of Today, out of its group (Discord, EPIC Cy, 1 Dec 2026); Arc keeps it in the group too,
    /// as it opens a link's tab right below its source.
    public static func inTabGroup(of source: UUID, atTop: Bool, item: (UUID) -> SidebarItem?) -> Slot? {
        guard let tab = item(source), tab.isTab else { return nil }
        var anchor = tab
        if let p = anchor.parentID, let split = item(p), split.isSplit { anchor = split }
        guard let groupID = anchor.parentID, let group = item(groupID), group.isTabGroup,
              let todayID = group.parentID, case .today? = item(todayID)?.container else { return nil }
        return Slot(parent: groupID, index: atTop ? 0 : group.children.count)
    }

    /// The slot in the group `source` (or the split it's a pane of) is in for a tab a link in it opened. With "Open
    /// folders on cards" on (`cards`) it is where new tabs go in that group, its top or its end as Settings ▸ Tabs ▸ "New
    /// tabs at the top" says (`atTop`), for every group in Today at any depth: one a person made, a ⌘-click group or a
    /// Tidy Tabs group, as Dia opens a link from a tab in a group in that group (2 Dec 2026). Without it a link from a
    /// group that isn't a Tidy Tabs one went to the top of Today, so two groups that look alike on cards placed it apart.
    /// A pinned group's links keep their own rule (#999), so it has no slot. With cards off, a Tidy Tabs group's slot
    /// (`inTabGroup`), as before.
    public static func inGroup(of source: UUID, atTop: Bool, cards: Bool, item: (UUID) -> SidebarItem?) -> Slot? {
        guard cards else { return inTabGroup(of: source, atTop: atTop, item: item) }
        guard let found = groupSlot(of: source, atTop: atTop, item: item), case .today = found.section else { return nil }
        return found.slot
    }

    /// Settings ▸ Links ▸ "Keep links in pinned folders" (Cra's own, off by default): the slot for a tab a link in `source`
    /// opened when `source` (or the split it's a pane of) is in a folder in Pinned, at any depth: right below `source` in
    /// that folder, after the tabs it opened before, as a Today tab's links line up (`belowSource`) and as Chrome and
    /// Firefox put a link's tab after its opener. Not the folder's top: "New tabs at the top" is for ⌘T's tabs, and a
    /// link's tab above its source read backwards. Nil for a loose pinned tab, a tab in Today or Favorites, and a tab in a
    /// live folder, which fills itself; their links keep Arc's rule (`belowSource`, #999).
    public static func inPinnedFolder(of source: UUID, item: (UUID) -> SidebarItem?) -> Slot? {
        guard let found = groupSlot(of: source, atTop: false, item: item), case .pinned = found.section,
              let folder = item(found.slot.parent), var anchor = item(source) else { return nil }
        if let p = anchor.parentID, let split = item(p), split.isSplit { anchor = split }
        guard let at = folder.children.firstIndex(of: anchor.id) else { return nil }
        return Slot(parent: folder.id, index: afterList(of: listRoots(of: anchor), in: folder, from: at + 1, item: item))
    }

    /// Where new tabs go in the group `source` (or the split it's a pane of) is in, at any depth: its top (`atTop`) or its
    /// end, and the section that group is in. Nil when `source` is no tab, is loose in a section, or is in a live folder
    /// or a folder inside one, which fills itself.
    static func groupSlot(of source: UUID, atTop: Bool, item: (UUID) -> SidebarItem?) -> (slot: Slot, section: ContainerKind)? {
        guard let tab = item(source), tab.isTab, var group = tab.parentID.flatMap(item) else { return nil }
        if group.isSplit, let holder = group.parentID.flatMap(item) { group = holder }
        guard group.isFolder else { return nil }
        // Up to the root, outside any live folder.
        var cur: SidebarItem? = group, hops = 0
        while let c = cur, hops < 64 {
            if c.isLiveFolder { return nil }
            if let section = c.container { return (Slot(parent: group.id, index: atTop ? 0 : group.children.count), section) }
            cur = c.parentID.flatMap(item)
            hops += 1
        }
        return nil
    }

}
