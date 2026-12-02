import Foundation

/// Settings ▸ Tabs ▸ "Open folders on cards" (#971) covers Tidy Tabs groups too (#1093, Victor 2 Dec 2026): with it on, a
/// Tidy Tabs group sits on a card as an open folder does, its tabs one level in, and opens and closes as a folder does.
/// Off, it is Arc's: a name over tabs that sit level with it, always open.
public enum TabGroupCards {
    /// The depth of a group's rows under its header at `depth`: one level in. Arc lists a Tidy Tabs group's tabs at its
    /// header's depth; on cards they sit one level in, so the group's card holds them (SidebarFolderCards).
    public static func childDepth(tabGroup: Bool, depth: Int, cards: Bool) -> Int {
        tabGroup && !cards ? depth : depth + 1
    }
}

extension WindowPrefs {
    /// Whether a folder or a Tidy Tabs group is open. A folder is open while a person has it open (`expandedFolders`).
    /// Arc's Tidy Tabs group is always open; on cards it opens and closes as a folder does, and is open until a person
    /// closes it (`collapsedTabGroups`), so a group made before the switch was turned on starts open.
    public func isExpanded(_ id: UUID, tabGroup: Bool, cards: Bool) -> Bool {
        tabGroup ? !(cards && collapsedTabGroups.contains(id)) : expandedFolders.contains(id)
    }

    /// Whether a folder or a Tidy Tabs group is open as recorded, cards aside: what FolderPeek reads to keep an open tab
    /// in sight. With cards off a group closed on them is drawn open and stays closed in `collapsedTabGroups`; a tab
    /// opened in it meanwhile is kept in sight all the same, so the group lists it when cards are back.
    public func isRecordedExpanded(_ id: UUID, tabGroup: Bool) -> Bool {
        isExpanded(id, tabGroup: tabGroup, cards: true)
    }

    /// Records a folder or a Tidy Tabs group opened or closed: a folder in `expandedFolders`, a group in
    /// `collapsedTabGroups`.
    public mutating func setExpanded(_ id: UUID, _ expanded: Bool, tabGroup: Bool) {
        if tabGroup {
            if expanded { collapsedTabGroups.remove(id) } else { collapsedTabGroups.insert(id) }
        } else if expanded {
            expandedFolders.insert(id)
        } else {
            expandedFolders.remove(id)
        }
    }
}
