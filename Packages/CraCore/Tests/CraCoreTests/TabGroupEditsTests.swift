import CraCore
import Foundation
import Testing

/// Open folders on cards: what a move does to a group, and the groups a person makes from a tab's menu.
struct TabGroupEditsTests {
    let space = UUID()

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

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

    /// New Group with Tab: on cards Settings ▸ Shortcuts and the command bar list it, and its key runs it; with cards off
    /// neither lists it. Every other command is offered either way.
    @Test func newGroupWithTabIsOfferedOnlyOnCards() {
        #expect(TabGroupEdits.offers(action: "newGroupWithTab", cards: true))
        #expect(!TabGroupEdits.offers(action: "newGroupWithTab", cards: false))
        for id in ["newBlankWindow", "newFolder", "renameTab", "newTab"] {
            #expect(TabGroupEdits.offers(action: id, cards: false) && TabGroupEdits.offers(action: id, cards: true), "\(id)")
        }
    }

    /// A loose Today tab or a pinned one: a group in its place, named the lowest free "Group N".
    @Test func aNewGroupTakesTheTabsPlace() {
        var today = SidebarItem.container(.today(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        let a = SidebarItem.tab("https://a.example", parent: today.id), b = SidebarItem.tab("https://b.example", parent: today.id)
        let p = SidebarItem.tab("https://p.example", parent: pinned.id)
        today.children = [a.id, b.id]
        pinned.children = [p.id]
        let all = lookup([today, pinned, a, b, p])
        #expect(TabGroupEdits.newGroup(with: b.id, item: all, folderTitles: []) == .init(parent: today.id, index: 1, name: "Group 1"))
        #expect(TabGroupEdits.newGroup(with: a.id, item: all, folderTitles: ["Group 1", "Work"])
            == .init(parent: today.id, index: 0, name: "Group 2"))
        #expect(TabGroupEdits.newGroup(with: p.id, item: all, folderTitles: []) == .init(parent: pinned.id, index: 0, name: "Group 1"))
    }

    /// A tab in a group, a ⌘-click group too: the new group goes inside that group, in the tab's place.
    @Test func aTabInAGroupGetsAGroupInside() {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var folder = SidebarItem.folder("Work", parent: pinned.id)
        var link = SidebarItem.folder("Group 1", parent: today.id)
        link.linkGroup = true
        let w0 = SidebarItem.tab("https://w0.example", parent: folder.id), w1 = SidebarItem.tab("https://w1.example", parent: folder.id)
        let l0 = SidebarItem.tab("https://l0.example", parent: link.id), l1 = SidebarItem.tab("https://l1.example", parent: link.id)
        folder.children = [w0.id, w1.id]
        link.children = [l0.id, l1.id]
        pinned.children = [folder.id]
        today.children = [link.id]
        let all = lookup([pinned, today, folder, link, w0, w1, l0, l1])
        #expect(TabGroupEdits.newGroup(with: w1.id, item: all, folderTitles: ["Work", "Group 1"])
            == .init(parent: folder.id, index: 1, name: "Group 2"))
        #expect(TabGroupEdits.newGroup(with: l0.id, item: all, folderTitles: ["Work", "Group 1"])
            == .init(parent: link.id, index: 0, name: "Group 2"))
    }

    /// A favorite, a pane of a split, a tab in a live folder or in a Tidy Tabs group, and anything but a tab: no group.
    @Test func noGroupWhereNoneCanGo() {
        var favorites = SidebarItem.container(.favorites(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        var today = SidebarItem.container(.today(spaceID: space))
        let favorite = SidebarItem.tab("https://f.example", parent: favorites.id)
        var split = SidebarItem.split(parent: today.id)
        let pane = SidebarItem.tab("https://pane.example", parent: split.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let pr = SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id)
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        let read = SidebarItem.tab("https://read.example", parent: tidy.id)
        favorites.children = [favorite.id]
        split.children = [pane.id]
        live.children = [pr.id]
        tidy.children = [read.id]
        pinned.children = [live.id]
        today.children = [split.id, tidy.id]
        let all = lookup([favorites, pinned, today, favorite, split, pane, live, pr, tidy, read])
        for id in [favorite.id, pane.id, pr.id, read.id, live.id, tidy.id, split.id, UUID()] {
            #expect(TabGroupEdits.newGroup(with: id, item: all, folderTitles: []) == nil)
        }
    }

    /// Move to Group ▸: Pinned's groups, then Today's, each nested one after the group around it; Tidy Tabs and ⌘-click
    /// groups too; a live folder and its tabs not.
    @Test func moveToGroupListsTheSpacesGroups() {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var work = SidebarItem.folder("Work", parent: pinned.id)
        let design = SidebarItem.folder("Design", parent: work.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let inLive = SidebarItem.folder("Hidden", parent: live.id)
        let tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        var link = SidebarItem.folder("Group 1", parent: today.id)
        link.linkGroup = true
        let tab = SidebarItem.tab("https://t.example", parent: today.id)
        work.children = [design.id]
        live.children = [inLive.id]
        pinned.children = [work.id, live.id]
        today.children = [tab.id, tidy.id, link.id]
        let all = lookup([pinned, today, work, design, live, inLive, tidy, link, tab])
        #expect(TabGroupEdits.moveTargets(in: [pinned.id, today.id], item: all) == [work.id, design.id, tidy.id, link.id])
        #expect(TabGroupEdits.moveTargets(in: [today.id], item: all) == [tidy.id, link.id])
    }

    /// On cards a tab's menu has Move to Group ▸ and no Move to Folder ▸ (discussion #987), as Dia's has. Move to Group ▸
    /// lists every folder Move to Folder ▸ does, a nested one too, in the same order, so cards lose none.
    @Test func moveToGroupListsEveryFolderMoveToFolderDoes() {
        let favorites = SidebarItem.container(.favorites(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        let home = Space(id: space, title: "Home", emoji: "", theme: SpaceTheme.presets[0], favoritesContainerID: favorites.id,
                         pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: Date())
        var blandet = SidebarItem.folder("Blandet", parent: pinned.id), release = SidebarItem.folder("Release", parent: blandet.id)
        let deep = SidebarItem.folder("Deep", parent: release.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let inLive = SidebarItem.folder("Hidden", parent: live.id)
        var trip = SidebarItem.folder("Trip", parent: today.id)
        let inner = SidebarItem.folder("Hotels", parent: trip.id), tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        release.children = [deep.id]
        blandet.children = [release.id]
        live.children = [inLive.id]
        trip.children = [inner.id]
        pinned.children = [blandet.id, live.id]
        today.children = [trip.id, tidy.id]
        let all = lookup([favorites, pinned, today, blandet, release, deep, live, inLive, trip, inner, tidy])
        let folders = FolderMoveTarget.menu(in: home) { (all($0)?.children ?? []).compactMap(all) }.map(\.folderID)
        #expect(folders == [blandet.id, release.id, deep.id])
        let groups = TabGroupEdits.moveTargets(in: [pinned.id, today.id], item: all)
        #expect(groups.filter(folders.contains) == folders)
        #expect(groups == [blandet.id, release.id, deep.id, trip.id, inner.id, tidy.id])
    }

    /// On cards a group's menu ends in Close below the line, as its ✕ does, and in Delete on a pinned group, which shows
    /// no ✕ (Dia). With cards off it is Arc's Delete Folder, which says what it does to the tabs.
    @Test func theLastRowIsCloseOrDeleteOnCards() {
        #expect(TabGroupEdits.removeRow(belowLine: true, cards: true) == "Close")
        #expect(TabGroupEdits.removeRow(belowLine: false, cards: true) == "Delete")
        for belowLine in [true, false] {
            #expect(TabGroupEdits.removeRow(belowLine: belowLine, cards: false) == "Delete Folder (archives tabs)")
        }
    }

    /// Today's archive takes each group whose every tab it takes, a group inside another too, inner ones first; a group
    /// that keeps a tab, a pane of a split too, stays, and so does one that had no tab before the pass.
    @Test func theArchiveTakesTheGroupsItEmpties() {
        var today = SidebarItem.container(.today(spaceID: space))
        var done = SidebarItem.folder("Done", parent: today.id), kept = SidebarItem.folder("Kept", parent: today.id)
        var inner = SidebarItem.folder("Inner", parent: kept.id)
        let empty = SidebarItem.folder("Empty", parent: today.id)
        var split = SidebarItem.split(parent: done.id)
        let d0 = SidebarItem.tab("https://d0.example", parent: done.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: split.id), p1 = SidebarItem.tab("https://p1.example", parent: split.id)
        let k0 = SidebarItem.tab("https://k0.example", parent: kept.id), i0 = SidebarItem.tab("https://i0.example", parent: inner.id)
        let loose = SidebarItem.tab("https://loose.example", parent: today.id)
        split.children = [p0.id, p1.id]
        done.children = [d0.id, split.id]
        inner.children = [i0.id]
        kept.children = [k0.id, inner.id]
        today.children = [done.id, kept.id, empty.id, loose.id]
        let all = lookup([today, done, kept, inner, empty, split, d0, p0, p1, k0, i0, loose])
        #expect(TabGroupEdits.goneWithArchive([d0.id, p0.id, p1.id, i0.id, loose.id], today: today.id, item: all) == [done.id, inner.id])
        #expect(TabGroupEdits.goneWithArchive([d0.id, p0.id, i0.id, k0.id], today: today.id, item: all) == [inner.id, kept.id],
                "a pane left keeps Done; Kept goes with Inner, inner one first")
        #expect(TabGroupEdits.goneWithArchive([], today: today.id, item: all).isEmpty)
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
