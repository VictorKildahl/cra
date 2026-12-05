import Foundation

/// What a move does to a group on Open folders on cards (`TabGroupCards`), after Dia 1.58: Dia's groups live in Today,
/// so on cards a group a person moves there stays a group. With cards off, Arc's rules.
public enum TabGroupEdits {
    /// Whether a folder moved into Today unpacks, its tabs taking its place. Arc's rule: every folder but a Tidy Tabs
    /// group and a ⌘-click group, which live in Today. On cards a group in Today stays a group, as in Dia, also one
    /// moved into a group there.
    public static func unpacksIntoToday(_ folder: SidebarItem, cards: Bool) -> Bool {
        !cards && folder.isFolder && !folder.isTabGroup && !folder.isLinkGroup
    }

    /// What a menu row calls the container it makes or names: Arc's Folder, and on cards Group, as cards draw every folder
    /// as Dia draws a group (New Group, Share Group…).
    public static func containerName(cards: Bool) -> String { cards ? "Group" : "Folder" }

    /// The Share row of a folder's menu, which copies its crabrowser.app link (FolderShareLink, #357): Arc's Share
    /// Folder…, and on cards Share Group…, as New Group in the same menu says Group. Its question and its toast say the
    /// same word (`containerName`).
    public static func shareRow(cards: Bool) -> String {
        "Share \(containerName(cards: cards))…"
    }

    /// The last row of a folder's menu, which archives its tabs and removes it: Arc's Delete Folder (archives tabs), and on
    /// cards Delete Group (archives tabs), as New Group and Share Group… in the same menu say Group (`containerName`).
    public static func removeRow(cards: Bool) -> String {
        "Delete \(containerName(cards: cards)) (archives tabs)"
    }

    /// The submenu of a tab's menu that lists the folders of its space (discussion #987; Arc's tab menu has none): Move to
    /// Folder, and on cards Move to Group, as cards draw each folder it lists as a group (`containerName`).
    public static func moveToRow(cards: Bool) -> String {
        "Move to \(containerName(cards: cards))"
    }

    /// The last row of that submenu, which makes a folder at the top of Pinned with the tab in it, its name ready to
    /// type: New Folder, and on cards New Group, as New Group in a folder's menu says (`containerName`).
    public static func moveToNewRow(cards: Bool) -> String {
        "New \(containerName(cards: cards))"
    }

    /// The tooltip of the button on a Tidy Tabs group's header that makes a folder in Pinned from the group: Arc's Create
    /// Folder, and on cards Create Group, as cards draw that folder as a group (`containerName`).
    public static func createFolderHelp(cards: Bool) -> String {
        "Create \(containerName(cards: cards))"
    }
}
