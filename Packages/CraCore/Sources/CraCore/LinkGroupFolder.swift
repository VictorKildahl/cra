import Foundation

/// Settings ▸ Links ▸ "Group links you ⌘-click" (Cra's own, off by default), after Dia 1.58.1's "⌘-clicking links creates
/// tab groups", measured on a running Dia (30 Nov 2026): ⌘-clicking a link in a loose Today tab makes a folder named
/// "Group N" in that tab's place, open, holding the tab and then the link's tab; the tab stays the one shown. Every
/// further ⌘-click from a tab in that folder adds its link's tab after that tab's list, the tabs it opened and the tabs
/// those opened, as Dia 1.60.1's group reads A, 1, 1a, 1b, 2, 3 (it went to the folder's end). When the folder is down
/// to one tab (the others closed or moved out) it goes away and that tab takes its place, so the folder is only there
/// while the links are. Renaming it keeps it as a plain folder, and so does a folder put inside it (`taking`).
///
/// A pinned tab's or a favorite's links (#999, brady-sewall), measured on Dia 1.58.2 the same evening: the tab stays where
/// it is. Its first ⌘-clicked link opens as a loose tab where new tabs go; the second makes "Group N" in that tab's place,
/// holding it and then the new one; later ones go after the list of the newest tab it opened there
/// (`LinkTabPlacement.listEnd`), as Dia's group reads 1, 1a, 1b, 2, 3. The group goes at one tab like any other, and
/// the tab left over is no longer waiting for a second link: the next link starts again with a loose tab.
public enum LinkGroupFolder {
    public enum Plan: Equatable, Sendable {
        /// Not grouped: the tab goes where a background link's tab goes anyway (`LinkTabPlacement`).
        case none
        /// Into the link group `source` is in, at `index`: after the list of `source`'s row (`LinkTabPlacement.afterList`),
        /// or for a pinned tab's or a favorite's group after the list of the newest tab it opened there (`listEnd`).
        case append(folder: UUID, index: Int)
        /// A new folder named `name` at `index` among `parent`'s children (where `source`'s row is now), that row moved
        /// into it: `source`, or the split it is a pane of (`row(of:)`).
        case group(parent: UUID, index: Int, name: String)
        /// A pinned tab's or a favorite's second link: a new folder named `name` at `index` among `parent`'s (Today's)
        /// children, where `first` (its first link's tab, loose in Today) is now, `first` moved into it.
        case gather(parent: UUID, index: Int, name: String, first: UUID)
    }

    /// Where a link ⌘-clicked in `source` goes. A tab in Today or in a link group is grouped with its links, and so is a
    /// pane of a split there, whose whole split takes the tab's place, as one row (#1339). A pinned tab or a favorite
    /// joins its link group in `today` (the folder's `linkGroupSource`), or gathers `pending`, the tab its last link opened
    /// while that's still loose in Today; with neither, its link opens loose (`.none`) and becomes the pending one. A pane
    /// of a pinned split and a tab in a folder of its own in Today open as they always have. `closed` gives a closed tab's
    /// copy, which says who opened it (`LinkTabPlacement.afterList`).
    public static func plan(source: UUID, item: (UUID) -> SidebarItem?, folderTitles: Set<String>, today: UUID?,
                            pending: UUID?, closed: ((UUID) -> SidebarItem?)? = nil) -> Plan {
        let row = row(of: source, item: item)
        guard let it = item(row), it.isTab || it.isSplit, let parentID = it.parentID, let parent = item(parentID) else { return .none }
        if parent.isLinkGroup {
            let start = parent.children.firstIndex(of: row).map { $0 + 1 } ?? parent.children.count
            let index = LinkTabPlacement.afterList(of: LinkTabPlacement.listRoots(of: it), in: parent, from: start, closed: closed,
                                                   item: item)
            return .append(folder: parentID, index: index)
        }
        if case .today? = parent.container, let at = parent.children.firstIndex(of: row) {
            return .group(parent: parentID, index: at, name: name(taken: folderTitles))
        }
        guard it.isTab, isPinnedOrFavorite(parent, item: item), let today, let todayItem = item(today) else { return .none }
        for id in todayItem.children {
            if let group = item(id), group.isLinkGroup, group.linkGroupSource == source {
                let index = LinkTabPlacement.listEnd(of: [source], in: id, closed: closed, item: item) ?? group.children.count
                return .append(folder: id, index: index)
            }
        }
        guard let pending, item(pending)?.isTab == true, let at = todayItem.children.firstIndex(of: pending) else { return .none }
        return .gather(parent: today, index: at, name: name(taken: folderTitles), first: pending)
    }

    /// Whether a link ⌘-clicked in `source` that opens loose (`.none`) is one a later link gathers: a pinned tab's or a
    /// favorite's, not a split pane's.
    public static func waitsForASecondLink(source: UUID, item: (UUID) -> SidebarItem?) -> Bool {
        guard let tab = item(source), tab.isTab, let parent = tab.parentID.flatMap(item), !parent.isSplit else { return false }
        return isPinnedOrFavorite(parent, item: item)
    }

    /// The row a group takes in its place for the tab `tab`: the split it is a pane of, which goes into the group whole,
    /// as one row, else `tab` itself. A ⌘-click group (#1339) and New Group with Tab (#1338) both take it.
    public static func row(of tab: UUID, item: (UUID) -> SidebarItem?) -> UUID {
        guard let split = item(tab)?.parentID.flatMap(item), split.isSplit else { return tab }
        return split.id
    }

    /// The link group `tab` is in, which its new title tells so Max ▸ Tidy Group Names looks at it again: its row's
    /// (`row(of:)`), so a pane's is the group its split is in, as one row (#1339). None for a tab in no link group.
    public static func group(of tab: UUID, item: (UUID) -> SidebarItem?) -> UUID? {
        guard let id = item(row(of: tab, item: item))?.parentID, item(id)?.isLinkGroup == true else { return nil }
        return id
    }

    /// Whether `start` is the pinned or favorites container or a folder in one.
    private static func isPinnedOrFavorite(_ start: SidebarItem, item: (UUID) -> SidebarItem?) -> Bool {
        var cur: SidebarItem? = start, hops = 0
        while let c = cur, hops < 64 {
            switch c.container {
            case .pinned?, .favorites?: return true
            case .today?: return false
            case nil: break
            }
            cur = c.parentID.flatMap(item)
            hops += 1
        }
        return false
    }

    /// Dia's name for a new group, "Group N", the lowest N no folder in the space is called already.
    public static func name(taken: Set<String>) -> String {
        var n = 1
        while taken.contains("Group \(n)") { n += 1 }
        return "Group \(n)"
    }

    /// A link group with one tab or none left goes away.
    public static func dissolves(_ folder: SidebarItem) -> Bool { folder.isLinkGroup && folder.children.count <= 1 }

    /// `group` once `child` is in it. A link group that gets a folder inside it, by New Folder Inside, by New Group on
    /// Open folders on cards, or by a drag, is the person's from then on, as a renamed one is: it is no link group any
    /// more, so it stays. Left one, `dissolves` would count the folder as a row, so the link group would stay at one tab
    /// beside it, or go while it still held it and leave the folder in its place. Any other child, or any other folder,
    /// leaves `group` as it is.
    public static func taking(_ child: SidebarItem, into group: SidebarItem) -> SidebarItem {
        guard group.isLinkGroup, child.isFolder else { return group }
        var kept = group
        kept.linkGroup = nil
        kept.linkGroupSource = nil
        return kept
    }
}
