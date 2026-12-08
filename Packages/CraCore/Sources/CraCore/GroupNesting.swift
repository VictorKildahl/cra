import Foundation

/// A group inside a group on Open folders on cards (`TabGroupCards`), after Dia 1.58: a box in a box, in Today as in
/// Pinned, drawn as a card in its group's card (`SidebarFolderCards`). New Group in a group's menu makes one, as Arc's
/// New Folder Inside makes a folder, and a group let go on a group goes in. A Tidy Tabs group holds only tabs and splits
/// and sits at the top of Today, so it takes no group and goes into none. With cards off, Arc's New Folder Inside.
public enum GroupNesting {
    /// Where New Group puts its group: named `name`, at `index` among `parent`'s children.
    public struct Place: Equatable, Sendable {
        public var parent: UUID
        public var index: Int
        public var name: String

        public init(parent: UUID, index: Int, name: String) {
            self.parent = parent; self.index = index; self.name = name
        }
    }

    /// New Group in `group`'s menu: an empty group at its top, where Arc's New Folder Inside puts a folder, named
    /// "Group N", the lowest N no folder of the space has (`folderTitles`), as Dia names a new group. In Today and in
    /// Pinned, in a ⌘-click group too. The walk up to the group's section stops after 64 steps, the bound each walk of
    /// the sidebar has against a parent cycle in a damaged file, so New Group nests 64 levels deep; it sets no limit of
    /// its own. None for a Tidy Tabs group, which holds only tabs and splits, for a live folder or a group in one, which
    /// fills itself from its service, and for a group in favorites.
    public static func newGroup(inside group: UUID, item: (UUID) -> SidebarItem?, folderTitles: Set<String>) -> Place? {
        guard let g = item(group), g.isFolder, !g.isTabGroup else { return nil }
        var around: SidebarItem? = g
        for _ in 0..<64 {
            guard let a = around, !a.isLiveFolder else { return nil }
            if let section = a.container {
                if case .favorites = section { return nil }
                return Place(parent: group, index: 0, name: LinkGroupFolder.name(taken: folderTitles))
            }
            around = a.parentID.flatMap(item)
        }
        return nil
    }

    /// Whether the group `group` holds `item`, moved or let go into it. A Tidy Tabs group holds only tabs and splits
    /// (Arc's tabGroup items) and sits at the top of Today, in no group. Every other group holds a group too.
    public static func holds(_ item: SidebarItem, in group: SidebarItem) -> Bool {
        if item.isTabGroup { return false }
        return !group.isTabGroup || item.isTab || item.isSplit
    }
}
