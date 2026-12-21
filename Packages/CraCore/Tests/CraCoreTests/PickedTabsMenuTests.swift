import Foundation
import CraCore
import Testing

/// The menu on several picked sidebar tabs (GitHub #356): Arc's sections, Copy URLs and Share for
/// all of them at once.
struct PickedTabsMenuTests {
    private func rows(_ picks: PickedTabsMenu.Picks) -> [String] {
        PickedTabsMenu.shown(for: picks).map { $0.map { PickedTabsMenu.title($0, for: picks) }.joined(separator: "|") }
    }

    /// Arc 1.17x, read over AX on 11 Nov 2026 with two Today tabs picked.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/356"))
    func todayTabsGetArcsRows() {
        #expect(rows(.init(count: 2)) == [
            "Copy Links|Share 2 Items…",
            "Change Icon…|Mute",
            "Open in Split View|Duplicate|Move to|New Folder with 2 Items",
            "Archive Tabs|Archive Tabs Below",
        ])
        let dimmed = PickedTabsMenu.shown(for: .init(count: 2)).joined().filter { !PickedTabsMenu.isEnabled($0, for: .init(count: 2)) }
        #expect(dimmed == ["changeIcon", "mute", "archiveBelow"])
    }

    /// The same Arc with an Easel among the picks: no tab-only rows, and Archive Items.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/356"))
    func anEaselLeavesOutTheTabOnlyRows() {
        #expect(rows(.init(count: 3, anyEasel: true)) == [
            "Copy Links|Share 3 Items…",
            "Open in Split View|Move to|New Folder with 3 Items",
            "Archive Items",
        ])
    }

    /// Arc 1.178.1 with two pinned tabs and two folders picked, read over AX on 18 Dec 2026 (#1972): the same menu on a
    /// folder's row and a tab's, no tab-only rows, Open in Split View dimmed, and Delete.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1972"))
    func aFolderAmongThePicksGetsArcsRows() {
        let picks = PickedTabsMenu.Picks(count: 4, clickedInToday: false, anyFolder: true)
        #expect(rows(picks) == [
            "Copy Links|Share 4 Items…",
            "Open in Split View|Move to|New Folder with 4 Items",
            "Delete",
        ])
        #expect(!PickedTabsMenu.isEnabled("openInSplitView", for: picks))
        #expect(PickedTabsMenu.isEnabled("archive", for: picks))
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 2, anyFolder: true)) == "New Folder with 2 Items")
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 2, cards: true, anyFolder: true)) == "New Group with 2 Items")
    }

    /// A pinned tab picked with a Today one, right-clicked: the tab menu without Archive Tabs Below.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/356"))
    func aPinnedRowHasNoArchiveTabsBelow() {
        #expect(rows(.init(count: 2, clickedInToday: false)).last == "Archive Tabs")
    }

    /// Five picks: Open in Split View stays, dimmed (a split takes four).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/356"))
    func splitViewIsDimmedPastFourPicks() {
        #expect(PickedTabsMenu.shows("openInSplitView", for: .init(count: 5)))
        #expect(!PickedTabsMenu.isEnabled("openInSplitView", for: .init(count: 5)))
        #expect(PickedTabsMenu.isEnabled("openInSplitView", for: .init(count: 4)))
        #expect(!PickedTabsMenu.shows("openInSplitView", for: .init(count: 3, anyInSplit: true)))
    }

    @Test func muteActsOnceSomethingPlaysOrIsMuted() {
        #expect(PickedTabsMenu.isEnabled("mute", for: .init(count: 2, anySound: true)))
        #expect(PickedTabsMenu.title("mute", for: .init(count: 2, allMuted: true)) == "Unmute")
        #expect(PickedTabsMenu.isEnabled("mute", for: .init(count: 2, allMuted: true)))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/356"))
    func shareLinksThePicksCurrentPages() throws {
        let a = SidebarItem.tab("https://news.example/story?utm_source=x&id=4", title: "Story", parent: nil)
        var b = SidebarItem.tab("https://docs.example/start", title: "Docs", parent: nil)
        b.data = .tab({ var t = TabData(url: "https://docs.example/start", title: "Docs"); t.url = "https://docs.example/page-2"; t.savedTitle = "Page 2"; return t }())
        let settings = SidebarItem.tab("cra://settings", title: "Settings", parent: nil)
        let folder = FolderShareLink.picked([a, b, settings])
        #expect(folder == FolderShareLink.Folder(title: "2 Items", items: [
            .link(title: "Story", url: "https://news.example/story?id=4"),
            .link(title: "Page 2", url: "https://docs.example/page-2"),
        ]))
        let link = try #require(FolderShareLink.url(for: folder))
        #expect(link.hasPrefix("https://crabrowser.app/folder#"))
        #expect(FolderShareLink.folder(from: link) == folder)
        #expect(FolderShareLink.url(for: FolderShareLink.picked([settings])) == nil)
    }

    /// Share N Items… with a folder picked (#1972): the folder goes in as a folder of its own, its tabs inside, and
    /// counts as one item.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1972"))
    func shareTakesAPickedFolderWhole() {
        let tab = SidebarItem.tab("https://news.example/story", title: "Story", parent: nil)
        let folder = SidebarItem.folder("Work", parent: nil)
        let inside = SidebarItem.tab("https://docs.example/plan", title: "Plan", parent: folder.id)
        let empty = SidebarItem.folder("Empty", parent: nil)
        let shared = FolderShareLink.picked([tab, folder, empty]) { $0 == folder.id ? [inside] : [] }
        #expect(shared == FolderShareLink.Folder(title: "2 Items", items: [
            .link(title: "Story", url: "https://news.example/story"),
            .folder(title: "Work", items: [.link(title: "Plan", url: "https://docs.example/plan")]),
        ]))
    }

    /// On Open folders on cards (after Dia) the row that makes Arc's folder at the top of Pinned makes a group in the first
    /// pick's place, and says Group, as New Group with Tab does for one tab. With an Easel among the picks it counts items,
    /// as Archive Items does. With cards off, Arc's row.
    @Test func onCardsTheRowMakesAGroup() {
        #expect(rows(.init(count: 2, cards: true)) == [
            "Copy Links|Share 2 Items…",
            "Change Icon…|Mute",
            "Open in Split View|Duplicate|Move to|New Group with 2 Tabs",
            "Archive Tabs|Archive Tabs Below",
        ])
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 3, anyEasel: true, cards: true)) == "New Group with 3 Items")
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 2, cards: false)) == "New Folder with 2 Items")
        #expect(PickedTabsMenu.title("newFolder", for: .init(count: 3, anyEasel: true)) == "New Folder with 3 Items")
    }

    /// Move to ▸ a space moves the picks one at a time, as the store's Move to does for one: a pinned pick joins the end of
    /// the space's Pinned, a Today pick the top of its Today. Two pinned tabs, a group and two Today tabs land in the
    /// order they were picked in, above the space's own Today. Cra moved them top first, and Today came out upside down.
    @Test func moveToKeepsThePicksInTheirOrder() {
        let p1 = UUID(), p2 = UUID(), group = UUID(), t1 = UUID(), t2 = UUID(), theirPinned = UUID(), theirToday = UUID()
        let picks = [(id: p1, pinned: true), (id: p2, pinned: true), (id: group, pinned: false), (id: t1, pinned: false),
                     (id: t2, pinned: false)]
        var pinned = [theirPinned], today = [theirToday]
        for id in PickedTabsMenu.moveOrder(picks) {
            if picks.contains(where: { $0.id == id && $0.pinned }) { pinned.append(id) } else { today.insert(id, at: 0) }
        }
        #expect(pinned == [theirPinned, p1, p2])
        #expect(today == [group, t1, t2, theirToday])
    }
}
