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
}
