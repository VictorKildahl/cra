import CraCore
import Foundation
import Testing

/// Settings ▸ Links ▸ "Group links you ⌘-click" (after Dia): where a ⌘-clicked link's tab goes.
struct LinkGroupFolderTests {
    let space = UUID()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func tab(_ parent: UUID) -> SidebarItem { var t = SidebarItem.tab("https://example.com", title: "t", parent: parent); t.createdAt = t0; return t }

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    /// A loose Today tab: a new "Group N" folder in its place, the tab and then the link's in it (Dia 1.58.1).
    @Test func aTodayTabStartsAGroupInItsPlace() {
        var today = SidebarItem.container(.today(spaceID: space))
        let a = tab(today.id), source = tab(today.id)
        today.children = [a.id, source.id]
        let plan = LinkGroupFolder.plan(source: source.id, item: lookup([today, a, source]), folderTitles: ["Group 1", "Work"])
        #expect(plan == .group(parent: today.id, index: 1, name: "Group 2"))
    }

    /// A tab already in a link group sends its links to the group's end.
    @Test func aTabInAGroupAddsToItsEnd() {
        var today = SidebarItem.container(.today(spaceID: space))
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        let source = tab(group.id), first = tab(group.id)
        group.children = [source.id, first.id]
        today.children = [group.id]
        #expect(LinkGroupFolder.plan(source: source.id, item: lookup([today, group, source, first]), folderTitles: ["Group 1"])
                == .append(folder: group.id, index: 2))
    }

    /// Pinned tabs, favorites, a plain folder's tabs and a split's panes aren't grouped.
    @Test func otherTabsAreNotGrouped() {
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        let pinnedTab = tab(pinned.id)
        pinned.children = [pinnedTab.id]
        var today = SidebarItem.container(.today(spaceID: space))
        var folder = SidebarItem.folder("Reading", parent: today.id)
        let inFolder = tab(folder.id)
        folder.children = [inFolder.id]
        var split = SidebarItem.split(parent: today.id)
        let pane = tab(split.id)
        split.children = [pane.id]
        today.children = [folder.id, split.id]
        let item = lookup([pinned, pinnedTab, today, folder, inFolder, split, pane])
        for id in [pinnedTab.id, inFolder.id, pane.id] {
            #expect(LinkGroupFolder.plan(source: id, item: item, folderTitles: []) == .none)
        }
    }

    @Test func namesTakeTheLowestFreeNumber() {
        #expect(LinkGroupFolder.name(taken: []) == "Group 1")
        #expect(LinkGroupFolder.name(taken: ["Group 1", "Group 3"]) == "Group 2")
    }

    /// Down to one tab, a link group goes; a plain folder never does.
    @Test func aGroupWithOneTabLeftGoes() {
        var group = SidebarItem.folder("Group 1", parent: nil)
        group.linkGroup = true
        group.children = [UUID(), UUID()]
        #expect(!LinkGroupFolder.dissolves(group))
        group.children.removeLast()
        #expect(LinkGroupFolder.dissolves(group))
        var plain = group
        plain.linkGroup = nil
        #expect(!LinkGroupFolder.dissolves(plain))
    }
}
