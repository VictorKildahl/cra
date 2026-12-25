import CraCore
import Foundation
import Testing

/// Open folders on cards: a tab group an extension makes in the engine (chrome.tabs.group) as a group in Today, with the
/// extension's name and color, and what a later change from the engine does to it after the person changed it in Cra.
struct EngineTabGroupTests {
    let home = UUID(), work = UUID()

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    func make(_ event: EngineTabGroup.Event, cards: Bool = true, _ all: [SidebarItem], takesGroups: Bool = true,
              titles: Set<String> = []) -> EngineTabGroup.Make? {
        EngineTabGroup.make(event, cards: cards, item: lookup(all), takesGroups: { _ in takesGroups }, folderTitles: { _ in titles })
    }

    /// Claude in Chrome groups two loose Today tabs as "Research", orange: a group in the first tab's place, with
    /// Claude's name and orange, holding both in the engine's order.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aGroupShowsInItsFirstTabsPlaceWithTheExtensionsNameAndColor() {
        var today = SidebarItem.container(.today(spaceID: home))
        let x = SidebarItem.tab("https://x.example", parent: today.id)
        let a = SidebarItem.tab("https://a.example", parent: today.id), b = SidebarItem.tab("https://b.example", parent: today.id)
        today.children = [x.id, b.id, a.id]
        let event = EngineTabGroup.Event(title: "Research", color: 8, tabs: [a.id, b.id])
        #expect(make(event, [today, x, a, b]) == .init(parent: today.id, index: 2, name: "Research", color: .orange, tabs: [a.id, b.id]))
    }

    /// The group keeps the id of the extension that made it, for its icon; an engine that doesn't say leaves none.
    @Test func aGroupKeepsTheExtensionThatMadeIt() {
        var today = SidebarItem.container(.today(spaceID: home))
        let a = SidebarItem.tab("https://a.example", parent: today.id)
        today.children = [a.id]
        #expect(make(.init(title: "Claude", color: 8, tabs: [a.id], maker: "claude"), [today, a])?.maker == "claude")
        #expect(make(.init(title: "Claude", color: 8, tabs: [a.id]), [today, a]).map { $0.maker == nil } == true)
    }

    /// With cards off the sidebar shows no group from an extension, and a change to one it shows does nothing; a
    /// closed group is forgotten.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func withCardsOffNothingShows() {
        var today = SidebarItem.container(.today(spaceID: home))
        var group = SidebarItem.folder("Research", parent: today.id)
        let a = SidebarItem.tab("https://a.example", parent: group.id), b = SidebarItem.tab("https://b.example", parent: today.id)
        group.children = [a.id]
        today.children = [group.id, b.id]
        let all = [today, group, a, b]
        #expect(make(.init(title: "Research", color: 1, tabs: [b.id]), cards: false, all) == nil)
        let link = EngineTabGroup.Link(group: group.id, tabs: [a.id], placed: [a.id], title: "Research", color: nil)
        let changed = EngineTabGroup.update(.init(title: "Done", color: 2, tabs: [b.id]), link: link, cards: false, item: lookup(all),
                                            hasPage: { _ in true })
        #expect(changed == .init(link: link))
        let closed = EngineTabGroup.update(.init(title: "", color: 0, tabs: []), link: link, cards: false, item: lookup(all),
                                           hasPage: { _ in true })
        #expect(closed == .init(link: nil))
    }

    /// One engine group can hold tabs of two spaces: the group shows in its first joining tab's space and holds that
    /// space's Today tabs only. A pinned tab, a favorite, a pane of a split and a tab in a live folder stay where they are
    /// and do not decide the place.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func onlyTheFirstTabsTodayJoins() {
        var favorites = SidebarItem.container(.favorites(spaceID: home)), pinned = SidebarItem.container(.pinned(spaceID: home))
        var today = SidebarItem.container(.today(spaceID: home)), otherToday = SidebarItem.container(.today(spaceID: work))
        var split = SidebarItem.split(parent: today.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let f = SidebarItem.tab("https://f.example", parent: favorites.id), p = SidebarItem.tab("https://p.example", parent: pinned.id)
        let pane = SidebarItem.tab("https://pane.example", parent: split.id), pr = SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id)
        let a = SidebarItem.tab("https://a.example", parent: today.id), o = SidebarItem.tab("https://o.example", parent: otherToday.id)
        favorites.children = [f.id]
        pinned.children = [p.id, live.id]
        live.children = [pr.id]
        split.children = [pane.id]
        today.children = [split.id, a.id]
        otherToday.children = [o.id]
        let all = [favorites, pinned, today, otherToday, split, live, f, p, pane, pr, a, o]
        let first = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [f.id, p.id, pane.id, pr.id, a.id, o.id])
        #expect(make(first, all) == .init(parent: today.id, index: 1, name: "Claude", color: .orange, tabs: [a.id]))
        let otherFirst = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [o.id, a.id])
        #expect(make(otherFirst, all) == .init(parent: otherToday.id, index: 0, name: "Claude", color: .orange, tabs: [o.id]))
        #expect(make(.init(title: "Claude", color: 8, tabs: [f.id, p.id, pane.id, pr.id]), all) == nil)
        #expect(make(.init(title: "Claude", color: 8, tabs: []), all) == nil)
    }

    /// A tab in a group of the person's gets the group inside that group, in its place, as New Group with Tab does; a tab
    /// in a Tidy Tabs group, which holds no group, gets it in the Tidy Tabs group's place.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aTabInAGroupGetsTheGroupInItsPlace() {
        var today = SidebarItem.container(.today(spaceID: home))
        var trip = SidebarItem.folder("Trip", parent: today.id), tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        let t0 = SidebarItem.tab("https://t0.example", parent: trip.id), t1 = SidebarItem.tab("https://t1.example", parent: trip.id)
        let r = SidebarItem.tab("https://r.example", parent: tidy.id)
        trip.children = [t0.id, t1.id]
        tidy.children = [r.id]
        today.children = [trip.id, tidy.id]
        let all = [today, trip, tidy, t0, t1, r]
        #expect(make(.init(title: "C", color: 1, tabs: [t1.id]), all)?.parent == trip.id)
        #expect(make(.init(title: "C", color: 1, tabs: [t1.id]), all)?.index == 1)
        #expect(make(.init(title: "C", color: 1, tabs: [r.id, t0.id]), all) == .init(parent: today.id, index: 1, name: "C", color: .blue, tabs: [r.id, t0.id]))
    }

    /// An untitled group is named "Group N", the lowest N no folder of the space has; Chromium's cyan, which Dia has no
    /// swatch for, is blue, grey is neutral, and a color a newer engine adds is neutral.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func anUntitledGroupIsGroupNAndItsColorIsDias() {
        var today = SidebarItem.container(.today(spaceID: home))
        let a = SidebarItem.tab("https://a.example", parent: today.id)
        today.children = [a.id]
        #expect(make(.init(title: "", color: 7, tabs: [a.id]), [today, a], titles: ["Group 1", "Work"])?.name == "Group 2")
        #expect(make(.init(title: "", color: 7, tabs: [a.id]), [today, a])?.color == .blue)
        #expect(make(.init(title: "", color: 0, tabs: [a.id]), [today, a])?.color == .neutral)
        #expect(make(.init(title: "", color: 99, tabs: [a.id]), [today, a])?.color == .neutral)
    }

    /// An incognito or a Blank Window space shows no group from an extension, as New Group with Tab makes none there.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aSpaceThatTakesNoGroupsShowsNone() {
        var today = SidebarItem.container(.today(spaceID: home))
        let a = SidebarItem.tab("https://a.example", parent: today.id)
        today.children = [a.id]
        #expect(make(.init(title: "Claude", color: 8, tabs: [a.id]), [today, a], takesGroups: false) == nil)
        #expect(make(.init(title: "Claude", color: 8, tabs: [a.id]), [today, a], takesGroups: true) != nil)
    }

    /// What Cra keeps of a group it made: the engine's tabs, the ones it placed, and the name and color it gave. Grey is
    /// kept as neutral, a color of the group's own, so a group inside a colored group shows the extension's grey.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aMadeGroupIsLinkedInMemory() {
        let a = UUID(), b = UUID(), group = UUID()
        let made = EngineTabGroup.Make(parent: UUID(), index: 0, name: "Claude", color: .orange, tabs: [a])
        let link = made.link(group: group, event: .init(title: "Claude", color: 8, tabs: [a, b]))
        #expect(link == .init(group: group, tabs: [a, b], placed: [a], title: "Claude", color: .orange))
        let grey = EngineTabGroup.Make(parent: UUID(), index: 0, name: "Group 1", color: .neutral, tabs: [a])
        #expect(grey.link(group: group, event: .init(title: "", color: 0, tabs: [a])).color == .neutral)
    }

    /// The sidebar group of a link, holding `held`, in Today with `loose` beside it.
    func linked(_ held: [SidebarItem], loose: [SidebarItem] = [], title: String = "Claude", color: GroupColor? = .orange)
        -> (today: SidebarItem, group: SidebarItem, all: [SidebarItem]) {
        var today = SidebarItem.container(.today(spaceID: home))
        var group = SidebarItem.folder(title, parent: today.id)
        group.groupColor = color
        group.children = held.map(\.id)
        today.children = [group.id] + loose.map(\.id)
        let inGroup = held.map { var t = $0; t.parentID = group.id; return t }
        let outside = loose.map { var t = $0; t.parentID = today.id; return t }
        return (today, group, [today, group] + inGroup + outside)
    }

    /// The extension's rename and color apply while the group has the name and color Cra gave it. Once the person
    /// renamed or recolored it in Cra, a later one from the engine leaves the person's, as a change stays in Cra.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func theExtensionsNameAndColorApplyUntilThePersonChangesThem() {
        let a = SidebarItem.tab("https://a.example", parent: nil)
        let link = EngineTabGroup.Link(group: UUID(), tabs: [a.id], placed: [a.id], title: "Claude", color: .orange)
        let done = EngineTabGroup.Event(title: "Done", color: 4, tabs: [a.id])
        var cra = linked([a])
        var asMade = link
        asMade.group = cra.group.id
        var after = asMade
        after.title = "Done"
        after.color = .green
        #expect(EngineTabGroup.update(done, link: asMade, cards: true, item: lookup(cra.all), hasPage: { _ in true })
                == .init(rename: "Done", recolor: .green, link: after))
        cra = linked([a], title: "Mine", color: .purple)
        asMade.group = cra.group.id
        #expect(EngineTabGroup.update(done, link: asMade, cards: true, item: lookup(cra.all), hasPage: { _ in true })
                == .init(link: asMade))
        // The same name and color again change nothing, and an empty name keeps the group's.
        cra = linked([a])
        asMade.group = cra.group.id
        let same = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [a.id])
        #expect(EngineTabGroup.update(same, link: asMade, cards: true, item: lookup(cra.all), hasPage: { _ in true }) == .init(link: asMade))
        let untitled = EngineTabGroup.Event(title: "", color: 8, tabs: [a.id])
        #expect(EngineTabGroup.update(untitled, link: asMade, cards: true, item: lookup(cra.all), hasPage: { _ in true }) == .init(link: asMade))
    }

    /// A tab the engine adds joins at the group's end. A tab the person dragged out of the group stays out when the
    /// engine changes the group again, and one already in the group (the person dragged it in) is not moved.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aTabThePersonDraggedOutIsNotPutBack() {
        let a = SidebarItem.tab("https://a.example", parent: nil), b = SidebarItem.tab("https://b.example", parent: nil)
        let c = SidebarItem.tab("https://c.example", parent: nil), d = SidebarItem.tab("https://d.example", parent: nil)
        let cra = linked([a, d], loose: [b, c])
        let link = EngineTabGroup.Link(group: cra.group.id, tabs: [a.id, b.id], placed: [a.id, b.id], title: "Claude", color: .orange)
        let event = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [a.id, b.id, c.id, d.id])
        var after = link
        after.tabs = event.tabs
        after.placed = [a.id, b.id, c.id, d.id]
        #expect(EngineTabGroup.update(event, link: link, cards: true, item: lookup(cra.all), hasPage: { _ in true })
                == .init(moveIn: [c.id], link: after))
    }

    /// A tab of another space, or a pinned one, that the engine adds later stays where it is.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aLaterTabOfAnotherSpaceOrPinnedStaysWhereItIs() {
        let a = SidebarItem.tab("https://a.example", parent: nil)
        var cra = linked([a])
        var otherToday = SidebarItem.container(.today(spaceID: work)), pinned = SidebarItem.container(.pinned(spaceID: home))
        let o = SidebarItem.tab("https://o.example", parent: otherToday.id), p = SidebarItem.tab("https://p.example", parent: pinned.id)
        otherToday.children = [o.id]
        pinned.children = [p.id]
        cra.all += [otherToday, pinned, o, p]
        let link = EngineTabGroup.Link(group: cra.group.id, tabs: [a.id], placed: [a.id], title: "Claude", color: .orange)
        let event = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [a.id, o.id, p.id])
        var after = link
        after.tabs = event.tabs
        #expect(EngineTabGroup.update(event, link: link, cards: true, item: lookup(cra.all), hasPage: { _ in true }) == .init(link: after))
    }

    /// A tab the extension takes out of its group (chrome.tabs.ungroup) goes right after the sidebar group, and joins
    /// again if the extension groups it again. One whose page closed in Cra (tab sleep) left the engine's group, not
    /// the person's: it stays in the sidebar group. One the person had moved out already stays where it is.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aTabTheExtensionUngroupsGoesOutRightAfterTheGroup() {
        let a = SidebarItem.tab("https://a.example", parent: nil), b = SidebarItem.tab("https://b.example", parent: nil)
        let c = SidebarItem.tab("https://c.example", parent: nil), d = SidebarItem.tab("https://d.example", parent: nil)
        let cra = linked([a, b, c], loose: [d])
        let link = EngineTabGroup.Link(group: cra.group.id, tabs: [a.id, b.id, c.id, d.id], placed: [a.id, b.id, c.id, d.id],
                                       title: "Claude", color: .orange)
        let event = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [a.id])
        var after = link
        after.tabs = [a.id]
        after.placed = [a.id, c.id]
        let update = EngineTabGroup.update(event, link: link, cards: true, item: lookup(cra.all), hasPage: { $0 != c.id })
        #expect(update == .init(moveOut: [b.id], link: after))
        var regrouped = after
        regrouped.tabs = [a.id, b.id]
        regrouped.placed = [a.id, b.id, c.id]
        let moved = linked([a, c], loose: [b, d])
        regrouped.group = moved.group.id
        var before = after
        before.group = moved.group.id
        #expect(EngineTabGroup.update(.init(title: "Claude", color: 8, tabs: [a.id, b.id]), link: before, cards: true,
                                      item: lookup(moved.all), hasPage: { _ in true }) == .init(moveIn: [b.id], link: regrouped))
    }

    /// chrome.tabs.ungroup of every tab closes the engine's group: the sidebar group goes, and what it still holds stays
    /// loose in its place. Cra forgets the engine's group.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func ungroupingEveryTabRemovesTheGroup() {
        let a = SidebarItem.tab("https://a.example", parent: nil), b = SidebarItem.tab("https://b.example", parent: nil)
        let cra = linked([a, b])
        let link = EngineTabGroup.Link(group: cra.group.id, tabs: [a.id, b.id], placed: [a.id, b.id], title: "Claude", color: .orange)
        let closed = EngineTabGroup.Event(title: "", color: 0, tabs: [])
        #expect(EngineTabGroup.update(closed, link: link, cards: true, item: lookup(cra.all), hasPage: { _ in true })
                == .init(separate: true, link: nil))
        // Its tabs closed in Cra already (the extension closed them, chrome.tabs.remove): the empty group goes.
        let empty = linked([])
        var gone = link
        gone.group = empty.group.id
        #expect(EngineTabGroup.update(closed, link: gone, cards: true, item: lookup(empty.all), hasPage: { _ in false })
                == .init(separate: true, link: nil))
    }

    /// Tab sleep closes a hidden page while its tab stays, so the engine's group closes when the last of its pages does.
    /// The sidebar group still holds those tabs: it stays, as the person's group, and Cra forgets the engine's. So does a
    /// group that holds only tabs the person put in it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aGroupWhosePagesClosedInCraStaysAsThePersons() {
        let a = SidebarItem.tab("https://a.example", parent: nil), b = SidebarItem.tab("https://b.example", parent: nil)
        let mine = SidebarItem.tab("https://mine.example", parent: nil)
        let cra = linked([a, b])
        let link = EngineTabGroup.Link(group: cra.group.id, tabs: [a.id, b.id], placed: [a.id, b.id], title: "Claude", color: .orange)
        let closed = EngineTabGroup.Event(title: "", color: 0, tabs: [])
        #expect(EngineTabGroup.update(closed, link: link, cards: true, item: lookup(cra.all), hasPage: { _ in false }) == .init(link: nil))
        let person = linked([mine], loose: [a, b])
        var theirs = link
        theirs.group = person.group.id
        #expect(EngineTabGroup.update(closed, link: theirs, cards: true, item: lookup(person.all), hasPage: { _ in true }) == .init(link: nil))
    }

    /// A group the person removed (Close, Separate Tabs) is not made again by a later change from the engine; Cra
    /// forgets the engine's group once it closes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2096"))
    func aGroupThePersonRemovedIsNotMadeAgain() {
        let a = SidebarItem.tab("https://a.example", parent: nil)
        let link = EngineTabGroup.Link(group: UUID(), tabs: [a.id], placed: [a.id], title: "Claude", color: .orange)
        let all = lookup([a])
        #expect(EngineTabGroup.update(.init(title: "Done", color: 1, tabs: [a.id, UUID()]), link: link, cards: true, item: all,
                                      hasPage: { _ in true }) == .init(link: link))
        #expect(EngineTabGroup.update(.init(title: "", color: 0, tabs: []), link: link, cards: true, item: all,
                                      hasPage: { _ in true }) == .init(link: nil))
    }
}
