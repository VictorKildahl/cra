import CraCore
import Foundation
import Testing

/// Open folders on cards: a group inside a group, made by New Group or let go there.
struct GroupNestingTests {
    let space = UUID()

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    /// New Group in a group's menu: an empty group named the lowest free "Group N" at the group's top, in a pinned group,
    /// a group in Today, a ⌘-click group, and a group twenty deep, as nesting sets no depth limit of its own.
    @Test func newGroupGoesInsideTheGroup() {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var work = SidebarItem.folder("Work", parent: pinned.id)
        var trip = SidebarItem.folder("Trip", parent: today.id)
        var link = SidebarItem.folder("Group 1", parent: today.id)
        link.linkGroup = true
        let w = SidebarItem.tab("https://w.example", parent: work.id), t = SidebarItem.tab("https://t.example", parent: trip.id)
        work.children = [w.id]
        trip.children = [t.id]
        pinned.children = [work.id]
        var nested: [SidebarItem] = []
        var outer = trip.id
        for n in 0..<20 {
            let g = SidebarItem.folder("Level \(n)", parent: outer)
            nested.append(g)
            outer = g.id
        }
        for i in nested.indices.dropLast() { nested[i].children = [nested[i + 1].id] }
        trip.children.append(nested[0].id)
        today.children = [trip.id, link.id]
        let all = lookup([pinned, today, work, trip, link, w, t] + nested)
        let taken: Set<String> = ["Work", "Trip", "Group 1"]
        #expect(GroupNesting.newGroup(inside: work.id, item: all, folderTitles: taken) == .init(parent: work.id, index: 0, name: "Group 2"))
        #expect(GroupNesting.newGroup(inside: trip.id, item: all, folderTitles: []) == .init(parent: trip.id, index: 0, name: "Group 1"))
        #expect(GroupNesting.newGroup(inside: link.id, item: all, folderTitles: taken) == .init(parent: link.id, index: 0, name: "Group 2"))
        let deepest = nested[nested.count - 1].id
        #expect(GroupNesting.newGroup(inside: deepest, item: all, folderTitles: taken) == .init(parent: deepest, index: 0, name: "Group 2"),
                "a group twenty deep still takes one")
    }

    /// A Tidy Tabs group holds only tabs and splits, a live folder fills itself, and favorites hold no group: no New
    /// Group there, nor on anything but a group.
    @Test func noNewGroupWhereNoneCanGo() {
        var favorites = SidebarItem.container(.favorites(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        var today = SidebarItem.container(.today(spaceID: space))
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        let read = SidebarItem.tab("https://read.example", parent: tidy.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let inLive = SidebarItem.folder("Hidden", parent: live.id)
        let inFavorites = SidebarItem.folder("Starred", parent: favorites.id)
        tidy.children = [read.id]
        live.children = [inLive.id]
        favorites.children = [inFavorites.id]
        pinned.children = [live.id]
        today.children = [tidy.id]
        let all = lookup([favorites, pinned, today, tidy, read, live, inLive, inFavorites])
        for id in [tidy.id, live.id, inLive.id, inFavorites.id, read.id, today.id, UUID()] {
            #expect(GroupNesting.newGroup(inside: id, item: all, folderTitles: []) == nil)
        }
    }

    /// A group holds a group, a ⌘-click group and a live folder too; a Tidy Tabs group holds only tabs and splits, and
    /// sits in no group.
    @Test func aTidyTabsGroupHoldsOnlyTabsAndSplits() {
        var link = SidebarItem.folder("Group 1", parent: nil)
        link.linkGroup = true
        var live = SidebarItem.folder("Pull Requests", parent: nil)
        live.liveFolder = LiveFolderData()
        let folder = SidebarItem.folder("Trip", parent: nil), tidy = SidebarItem.tabGroup("Reading", parent: nil)
        let tab = SidebarItem.tab("https://t.example", parent: nil), split = SidebarItem.split(parent: nil)
        for group in [folder, link] {
            for item in [tab, split, folder, link, live] { #expect(GroupNesting.holds(item, in: group)) }
            #expect(!GroupNesting.holds(tidy, in: group), "a Tidy Tabs group sits at the top of Today")
        }
        #expect(GroupNesting.holds(tab, in: tidy) && GroupNesting.holds(split, in: tidy))
        for item in [folder, link, live, tidy] { #expect(!GroupNesting.holds(item, in: tidy)) }
    }
}
