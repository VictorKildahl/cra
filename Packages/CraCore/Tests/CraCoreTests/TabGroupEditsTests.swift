import CraCore
import Foundation
import Testing

/// Open folders on cards: what a move does to a group.
struct TabGroupEditsTests {
    /// Arc unpacks a folder moved into Today, but not a Tidy Tabs group or a ⌘-click group; on cards none unpacks, as
    /// Dia's groups live in Today. A tab is no folder, so it never unpacks.
    @Test func aGroupInTodayStaysOnCards() {
        var link = SidebarItem.folder("Group 1", parent: nil)
        link.linkGroup = true
        let folder = SidebarItem.folder("Work", parent: nil), tidy = SidebarItem.tabGroup("Reading", parent: nil)
        #expect(TabGroupEdits.unpacksIntoToday(folder, cards: false))
        #expect(!TabGroupEdits.unpacksIntoToday(tidy, cards: false))
        #expect(!TabGroupEdits.unpacksIntoToday(link, cards: false))
        for f in [folder, tidy, link] { #expect(!TabGroupEdits.unpacksIntoToday(f, cards: true), "\(f.title ?? "")") }
        let tab = SidebarItem.tab("https://t.example", parent: nil)
        #expect(!TabGroupEdits.unpacksIntoToday(tab, cards: false) && !TabGroupEdits.unpacksIntoToday(tab, cards: true))
    }

    /// The Share row says Group on cards, as New Group in the same menu does, and Arc's Share Folder… with cards off; its
    /// question and its toast say the same word.
    @Test func theShareRowSaysGroupOnCards() {
        #expect(TabGroupEdits.shareRow(cards: true) == "Share Group…")
        #expect(TabGroupEdits.shareRow(cards: false) == "Share Folder…")
        #expect(TabGroupEdits.containerName(cards: true) == "Group")
        #expect(TabGroupEdits.containerName(cards: false) == "Folder")
    }

    /// A folder's menu ends in Delete Group (archives tabs) on cards, as New Group and Share Group… in it say Group, and in
    /// Arc's Delete Folder (archives tabs) with cards off. The row does the same with either word.
    @Test func theDeleteRowSaysGroupOnCards() {
        #expect(TabGroupEdits.removeRow(cards: true) == "Delete Group (archives tabs)")
        #expect(TabGroupEdits.removeRow(cards: false) == "Delete Folder (archives tabs)")
    }

    /// The button on a Tidy Tabs group's header that makes a folder in Pinned from it says Create Group on cards, where
    /// that folder is drawn as a group, and Arc's Create Folder with cards off.
    @Test func theCreateFolderButtonSaysGroupOnCards() {
        #expect(TabGroupEdits.createFolderHelp(cards: true) == "Create Group")
        #expect(TabGroupEdits.createFolderHelp(cards: false) == "Create Folder")
    }

    /// A tab's Move to Folder ▸ (discussion #987) is Move to Group ▸ on cards, and its New Folder, which makes one around
    /// the tab, is New Group, as a folder's menu says New Group there. With cards off both are the words of main.
    @Test func theMoveToFolderRowsSayGroupOnCards() {
        #expect(TabGroupEdits.moveToRow(cards: true) == "Move to Group")
        #expect(TabGroupEdits.moveToRow(cards: false) == "Move to Folder")
        #expect(TabGroupEdits.moveToNewRow(cards: true) == "New Group")
        #expect(TabGroupEdits.moveToNewRow(cards: false) == "New Folder")
    }

    /// The menu on several picked tabs (#356) says New Group with N Items on cards, and the folder it makes, as the one a
    /// tab's New Group makes, is called New Group, its name ready to type. With cards off both are Arc's New Folder.
    @Test func newGroupsAreCalledGroupOnCards() {
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 2, cards: true)) == "New Group with 2 Items")
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 3)) == "New Folder with 3 Items")
        #expect(TabGroupEdits.newName(cards: true) == "New Group")
        #expect(TabGroupEdits.newName(cards: false) == "New Folder")
    }
}
