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

    /// The commands only cards offer: Settings ▸ Shortcuts and the command bar list them, and their keys run them, while
    /// cards are on. New Group with Tab has no key of its own: Dia's ⌃⌘N is Arc's Blank Window in Cra, so a person gives it
    /// one in Settings.
    public static let cardsActions: Set<String> = ["newGroupWithTab"]

    /// Whether the command `id` is offered: every command but those of cards, and those while cards are on.
    public static func offers(action id: String, cards: Bool) -> Bool { cards || !cardsActions.contains(id) }

    /// Where New Group with Tab puts its group: named `name`, at `index` among `parent`'s children, the tab's place.
    public struct NewGroup: Equatable, Sendable {
        public var parent: UUID
        public var index: Int
        public var name: String

        public init(parent: UUID, index: Int, name: String) {
            self.parent = parent; self.index = index; self.name = name
        }
    }

    /// New Group with Tab on `tab`: a group in its place named "Group N", the lowest N no folder of the space has
    /// (`folderTitles`), as Dia names a new group. In Today or Pinned, loose or in a folder, which then holds the new group.
    /// None for a favorite, a pane of a split, or a tab in a live folder or a Tidy Tabs group: a live folder fills itself,
    /// and a Tidy Tabs group holds only tabs and splits. The walk up to the tab's section stops after 64 steps, as each
    /// walk of the sidebar does.
    public static func newGroup(with tab: UUID, item: (UUID) -> SidebarItem?, folderTitles: Set<String>) -> NewGroup? {
        guard let t = item(tab), t.isTab, let parentID = t.parentID, let parent = item(parentID), !parent.isSplit,
              !parent.isTabGroup, let index = parent.children.firstIndex(of: tab) else { return nil }
        var around: SidebarItem? = parent
        for _ in 0..<64 {
            guard let a = around, !a.isLiveFolder else { return nil }
            if let section = a.container {
                if case .favorites = section { return nil }
                return NewGroup(parent: parentID, index: index, name: LinkGroupFolder.name(taken: folderTitles))
            }
            around = a.parentID.flatMap(item)
        }
        return nil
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

    /// The row of the menu on several picked tabs (#356) that makes a folder around them at the top of Pinned, its name
    /// ready to type: Arc's New Folder with N Items, and on cards New Group with N Items, as a tab's New Group says
    /// (`containerName`).
    public static func pickedNewRow(count: Int, cards: Bool) -> String {
        "New \(containerName(cards: cards)) with \(count) Items"
    }

    /// The name a new folder gets before it is typed over, from those rows, New Folder in the sidebar's and the Tabs
    /// menu, and the command bar: Arc's New Folder, and on cards New Group, as the row that makes it says.
    public static func newName(cards: Bool) -> String {
        "New \(containerName(cards: cards))"
    }

    /// The tooltip of the button on a Tidy Tabs group's header that makes a folder in Pinned from the group: Arc's Create
    /// Folder, and on cards Create Group, as cards draw that folder as a group (`containerName`).
    public static func createFolderHelp(cards: Bool) -> String {
        "Create \(containerName(cards: cards))"
    }
}
