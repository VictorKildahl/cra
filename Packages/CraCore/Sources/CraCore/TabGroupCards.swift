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
