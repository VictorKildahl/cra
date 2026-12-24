import CraCore
import Foundation
import Testing

/// What the person changes in the sidebar group of an extension's tab group goes to the engine, so the extension hears of
/// it, and what the extension changes is not sent back to it (`EngineTabGroup.look`).
struct EngineTabGroupEditsTests {
    typealias Look = (edit: EngineTabGroup.Edit?, link: EngineTabGroup.Link)

    /// A space's Today with the group Claude, orange (8), linked to an engine group of the tabs a and b, and c loose after
    /// it. `tabs` names more tabs the engine's group holds.
    final class Sidebar {
        var items: [UUID: SidebarItem] = [:]
        var asleep: Set<UUID> = []
        var cards = true
        var linked: Set<UUID>
        var link: EngineTabGroup.Link
        let today: UUID, pinned: UUID, group: UUID, a: UUID, b: UUID, c: UUID, p: UUID

        init(alsoInTheEngine more: (Sidebar) -> [UUID] = { _ in [] }) {
            let space = UUID()
            var today = SidebarItem.container(.today(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
            var group = SidebarItem.folder("Claude", parent: today.id)
            group.groupColor = .orange
            let a = SidebarItem.tab("https://a.example", parent: group.id), b = SidebarItem.tab("https://b.example", parent: group.id)
            let c = SidebarItem.tab("https://c.example", parent: today.id), p = SidebarItem.tab("https://p.example", parent: pinned.id)
            group.children = [a.id, b.id]
            today.children = [group.id, c.id]
            pinned.children = [p.id]
            (self.today, self.pinned, self.group, self.a, self.b, self.c, self.p) = (today.id, pinned.id, group.id, a.id, b.id, c.id, p.id)
            linked = [group.id]
            link = .init(group: group.id, tabs: [], placed: [a.id, b.id], title: "Claude", color: .orange)
            for item in [today, pinned, group, a, b, c, p] { items[item.id] = item }
            let event = EngineTabGroup.Event(title: "Claude", color: 8, tabs: [a.id, b.id] + more(self))
            link.tabs = event.tabs
            link = EngineTabGroup.shared(link, event: event)
        }

        func move(_ id: UUID, to parent: UUID) {
            items[items[id]!.parentID!]!.children.removeAll { $0 == id }
            items[parent]!.children.append(id)
            items[id]!.parentID = parent
        }

        /// A tab that is gone from the sidebar, or a group with what it holds loose in its section.
        func remove(_ id: UUID) {
            for child in items[id]!.children { move(child, to: today) }
            items[items[id]!.parentID!]!.children.removeAll { $0 == id }
            items[id] = nil
        }

        func add(_ item: SidebarItem) -> UUID {
            items[item.id] = item
            items[item.parentID!]!.children.append(item.id)
            return item.id
        }

        func look() -> Look {
            EngineTabGroup.look(link, linked: linked, cards: cards, item: { self.items[$0] }, hasPage: { !self.asleep.contains($0) })
        }

        /// A look whose edit the engine takes, but for the tabs it refuses.
        func send(refused: Set<UUID> = []) -> EngineTabGroup.Edit? {
            let (edit, after) = look()
            let before = link
            link = after
            if let edit {
                link = EngineTabGroup.answered(edit, before: before, after: after, tabs: after.tabs.filter { !refused.contains($0) })
            }
            return edit
        }

        /// The tab's page closes in Cra; it has none until it is taken out of `asleep`.
        func closePage(of tab: UUID) {
            asleep.insert(tab)
            link = EngineTabGroup.pageClosed(tab, link: link)
        }

        /// The engine tells of its group, and Cra applies it to the sidebar as EngineTabGroups does.
        func hear(title: String = "Claude", color: Int = 8, _ tabs: [UUID]) -> EngineTabGroup.Update {
            let update = EngineTabGroup.update(.init(title: title, color: color, tabs: tabs), link: link, cards: cards,
                                               item: { self.items[$0] }, hasPage: { !self.asleep.contains($0) })
            if let name = update.rename { items[group]!.title = name }
            if let color = update.recolor { items[group]!.groupColor = color }
            for t in update.moveOut { move(t, to: today) }
            for t in update.moveIn { move(t, to: group) }
            if let link = update.link { self.link = link }
            return update
        }

        var name: String? { items[group]?.title }
        var color: GroupColor? { items[group]?.groupColor }
    }

    // MARK: Each direction

    /// A rename and a color picked in the sidebar go to the engine once, in Chromium's color, and the engine's own word of
    /// them changes nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aNewNameAndColorGoToTheExtension() {
        let cra = Sidebar()
        cra.items[cra.group]!.title = "Mine"
        #expect(cra.send() == .init(title: "Mine"))
        cra.items[cra.group]!.groupColor = .amber
        #expect(cra.send() == .init(color: 3))
        #expect(cra.send() == nil, "sent once")
        #expect(cra.hear(title: "Mine", color: 3, [cra.a, cra.b]) == .init(link: cra.link))
        #expect(cra.send() == nil)
        // A name removed leaves the engine's group untitled.
        cra.items[cra.group]!.title = nil
        #expect(cra.send() == .init(title: ""))
    }

    /// A tab dragged into the group joins the engine's, one in a split or a group inside it too, and the engine's own word
    /// of it does not pull it out of there.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabDraggedInJoinsTheExtensionsGroup() {
        let cra = Sidebar()
        cra.move(cra.c, to: cra.group)
        #expect(cra.send() == .init(add: [cra.c]))
        #expect(cra.hear([cra.a, cra.b, cra.c]) == .init(link: cra.link))
        #expect(cra.send() == nil)
        let inner = cra.add(.folder("Trip", parent: cra.group)), split = cra.add(.split(parent: cra.group))
        let d = cra.add(.tab("https://d.example", parent: inner)), e = cra.add(.tab("https://e.example", parent: split))
        #expect(cra.send() == .init(add: [d, e]))
        #expect(cra.hear([cra.a, cra.b, cra.c, d, e]) == .init(link: cra.link))
        // Moved around inside the group, it is still in it.
        cra.move(cra.a, to: inner)
        #expect(cra.send() == nil)
    }

    /// A tab dragged out of the group, or pinned, leaves the engine's. The extension can group it again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabDraggedOutLeavesTheExtensionsGroup() {
        let cra = Sidebar()
        cra.move(cra.b, to: cra.pinned)
        #expect(cra.send() == .init(remove: [cra.b]))
        #expect(cra.hear([cra.a]) == .init(link: cra.link))
        #expect(cra.send() == nil)
        cra.move(cra.b, to: cra.today)
        #expect(cra.send() == nil)
        #expect(cra.hear([cra.a, cra.b]).moveIn == [cra.b])
        #expect(cra.send() == nil)
    }

    /// The last tab dragged out leaves the engine's group with none, which closes it, and the empty sidebar group goes.
    /// Separate Tabs takes every tab out at once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func theLastTabLeavingClosesTheGroup() {
        let cra = Sidebar()
        cra.move(cra.a, to: cra.today)
        #expect(cra.send() == .init(remove: [cra.a]))
        cra.move(cra.b, to: cra.today)
        #expect(cra.send() == .init(remove: [cra.b]))
        #expect(cra.hear(title: "", color: 0, []) == .init(separate: true, link: nil))
        let separated = Sidebar()
        separated.remove(separated.group)
        #expect(separated.send() == .init(remove: [separated.a, separated.b]))
        #expect(separated.hear(title: "", color: 0, []) == .init(link: nil))
    }

    /// A name, a color, a tab in and a tab out from the extension show in the sidebar and are not sent back to it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aChangeFromTheExtensionIsNotSentBack() {
        let cra = Sidebar()
        _ = cra.hear(title: "Done", color: 4, [cra.a, cra.c])
        #expect(cra.name == "Done" && cra.color == .green)
        #expect(cra.items[cra.group]!.children == [cra.a, cra.c])
        #expect(cra.send() == nil)
        // One it takes out of a group inside the group stays there, and is not put back in the engine's group.
        let inner = cra.add(.folder("Trip", parent: cra.group))
        cra.move(cra.c, to: inner)
        _ = cra.hear(title: "Done", color: 4, [cra.a])
        #expect(cra.items[cra.c]?.parentID == inner)
        #expect(cra.send() == nil)
        // Cyan, which Cra shows as blue, and no title, which leaves the name, are no change of the person's.
        _ = cra.hear(title: "", color: 7, [cra.a])
        #expect(cra.name == "Done" && cra.color == .blue)
        #expect(cra.send() == nil)
    }

    // MARK: The start

    /// A group just linked, as after a launch: the engine's state is the start. Nothing is sent, also when the engine's group
    /// holds tabs that did not join the sidebar's (a pinned one), and those stay in it through the person's changes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func theFirstLookSendsNothing() {
        let cra = Sidebar(alsoInTheEngine: { [$0.p] })
        #expect(cra.link.tabs == [cra.a, cra.b, cra.p])
        #expect(cra.send() == nil)
        cra.items[cra.group]!.title = "Mine"
        cra.move(cra.a, to: cra.today)
        #expect(cra.send() == .init(title: "Mine", remove: [cra.a]))
        #expect(cra.link.tabs == [cra.b, cra.p])
        cra.remove(cra.group)
        #expect(cra.send() == .init(remove: [cra.b]))
        // An untitled group shows as Group 1, which is Cra's name and not the person's.
        var made = EngineTabGroup.Link(group: UUID(), tabs: [], placed: [], title: "Group 1", color: .neutral)
        made = EngineTabGroup.shared(made, event: .init(title: "", color: 0, tabs: []))
        var group = SidebarItem.folder("Group 1", parent: nil)
        group.groupColor = .neutral
        #expect(EngineTabGroup.look(made, linked: [], cards: true, item: { _ in group }, hasPage: { _ in true }).edit == nil)
    }

    /// An engine that takes no edits: whatever the person changes stays in Cra. So does it once the engine says that it does
    /// not know the group, and then the person's name stays when the extension renames the group.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func anEngineThatTakesNoEditsGetsNone() throws {
        let old = Sidebar()
        old.link.shared = nil
        old.items[old.group]!.title = "Mine"
        old.move(old.a, to: old.today)
        #expect(old.look().edit == nil)
        #expect(old.look().link == old.link)
        let cra = Sidebar()
        cra.items[cra.group]!.title = "Mine"
        let before = cra.link, (edit, after) = cra.look()
        cra.link = EngineTabGroup.answered(try #require(edit), before: before, after: after, tabs: nil)
        #expect(cra.send() == nil)
        _ = cra.hear(title: "Done", [cra.a, cra.b])
        #expect(cra.name == "Mine")
    }

    /// With cards off nothing is sent, and what changed meanwhile is not sent once they are on again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func withCardsOffNothingIsSentThenOrLater() {
        let cra = Sidebar()
        cra.cards = false
        cra.items[cra.group]!.title = "Mine"
        cra.items[cra.group]!.groupColor = .red
        cra.move(cra.a, to: cra.today)
        #expect(cra.send() == nil)
        cra.cards = true
        #expect(cra.send() == nil)
        _ = cra.hear([cra.a, cra.b])
        #expect(cra.name == "Mine" && cra.color == .red, "the extension changed neither")
        cra.move(cra.b, to: cra.today)
        #expect(cra.send() == .init(remove: [cra.b]))
    }

    // MARK: Pages

    /// A tab whose page closed (tab sleep) is not dragged out: nothing is sent while it sleeps, and it joins again when it
    /// wakes, before or after the engine tells that its last page left.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"), arguments: [true, false])
    func aTabThatSleepsStaysAndJoinsAgainWhenItWakes(engineTellsFirst: Bool) {
        let cra = Sidebar()
        cra.asleep = [cra.b]
        #expect(cra.look().edit == nil)
        cra.link = EngineTabGroup.pageClosed(cra.b, link: cra.link)
        if engineTellsFirst {
            _ = cra.hear([cra.a])
            #expect(cra.send() == nil)
        }
        cra.asleep = []
        if !engineTellsFirst { _ = cra.hear([cra.a]) }
        #expect(cra.items[cra.b]?.parentID == cra.group)
        #expect(cra.send() == .init(add: [cra.b]))
    }

    /// A tab with no page yet joins once it has one. A tab dragged out asleep has nothing to take out, and a tab that is
    /// gone from the sidebar closes its page itself.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabWithNoPageIsNoChange() {
        let cra = Sidebar()
        cra.asleep = [cra.b, cra.c]
        cra.move(cra.c, to: cra.group)
        cra.link = EngineTabGroup.pageClosed(cra.b, link: cra.link)
        cra.move(cra.b, to: cra.today)
        #expect(cra.send() == nil)
        cra.asleep = []
        #expect(cra.send() == .init(add: [cra.c]))
        cra.remove(cra.a)
        #expect(cra.send() == nil)
    }

    /// A tab in the sidebar group that is not in the engine's does not join because its page closes and comes back: one the
    /// extension took out that stays in a group inside, and one dragged in with cards off, with a page or without.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabNotInTheEnginesGroupDoesNotJoinWhenItWakes() {
        func sleepAndWake(_ tab: UUID, in cra: Sidebar) -> EngineTabGroup.Edit? {
            cra.asleep = [tab]
            cra.link = EngineTabGroup.pageClosed(tab, link: cra.link)
            #expect(cra.send() == nil)
            cra.asleep = []
            return cra.send()
        }
        let taken = Sidebar()
        let inner = taken.add(.folder("Trip", parent: taken.group))
        taken.move(taken.b, to: inner)
        #expect(taken.send() == nil)
        _ = taken.hear([taken.a])
        #expect(taken.items[taken.b]?.parentID == inner)
        #expect(sleepAndWake(taken.b, in: taken) == nil)
        for asleep in [false, true] {
            let cra = Sidebar()
            cra.cards = false
            if asleep { cra.asleep = [cra.c] }
            cra.move(cra.c, to: cra.group)
            #expect(cra.send() == nil)
            cra.cards = true
            #expect(sleepAndWake(cra.c, in: cra) == nil)
        }
    }

    /// A tab the engine does not take, whose page is in a window an extension opened, stays in the sidebar group and is not
    /// offered at every change. Out of the group there is nothing to take out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabTheEngineDoesNotTakeIsAskedOnce() {
        let cra = Sidebar()
        cra.move(cra.c, to: cra.group)
        #expect(cra.send(refused: [cra.c]) == .init(add: [cra.c]))
        #expect(cra.send() == nil)
        cra.move(cra.c, to: cra.today)
        #expect(cra.send() == nil)
    }

    /// A tab whose page the engine did not take joins with its next page: an Easel that a web address is typed in, and a tab
    /// of the group that went to Safari's engine and comes back. The tab stays in the sidebar group all the time.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabTheEngineDidNotTakeJoinsWithItsNextPage() {
        let cra = Sidebar()
        cra.move(cra.c, to: cra.group)
        #expect(cra.send(refused: [cra.c]) == .init(add: [cra.c]))
        #expect(cra.send() == nil)
        cra.closePage(of: cra.c)
        #expect(cra.send() == nil)
        cra.asleep = []
        #expect(cra.send() == .init(add: [cra.c]))
        #expect(cra.hear([cra.a, cra.b, cra.c]) == .init(link: cra.link))

        cra.closePage(of: cra.b)
        cra.asleep = []
        #expect(cra.send(refused: [cra.b]) == .init(add: [cra.b]))
        #expect(cra.hear([cra.a, cra.c]) == .init(link: cra.link))
        #expect(cra.items[cra.b]?.parentID == cra.group)
        cra.closePage(of: cra.b)
        cra.asleep = []
        #expect(cra.send() == .init(add: [cra.b]))
        #expect(cra.send() == nil)
    }

    /// A tab the engine did not take does not join once it is out of the sidebar group, dragged out before its next page or
    /// in the same moment, and is forgotten: one dragged out, one closed for good, and those of a group that is gone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabTheEngineDidNotTakeIsForgottenOutsideTheGroup() {
        for closesFirst in [false, true] {
            let cra = Sidebar()
            cra.move(cra.c, to: cra.group)
            #expect(cra.send(refused: [cra.c]) == .init(add: [cra.c]))
            #expect(cra.link.shared?.refused == [cra.c])
            if closesFirst { cra.closePage(of: cra.c) }
            cra.move(cra.c, to: cra.today)
            #expect(cra.send() == nil)
            #expect(cra.link.shared?.refused == [] && cra.link.shared?.waiting == [])
            if !closesFirst { cra.closePage(of: cra.c) }
            cra.asleep = []
            #expect(cra.send() == nil)
            cra.move(cra.c, to: cra.group)
            #expect(cra.send() == .init(add: [cra.c]), "dragged in again")
        }
        for gone in [\Sidebar.c, \Sidebar.group] {
            let cra = Sidebar()
            cra.move(cra.c, to: cra.group)
            _ = cra.send(refused: [cra.c])
            cra.remove(cra[keyPath: gone])
            _ = cra.send()
            #expect(cra.link.shared?.refused == [])
        }
    }

    /// The extension takes a tab that Cra's edit could not bring into its group itself, and takes it out again: its next
    /// page does not join. It stays in the group inside, as any tab the extension takes out of there.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aTabTheExtensionTookInAndOutDoesNotJoinWithItsNextPage() {
        let cra = Sidebar()
        let inner = cra.add(.folder("Trip", parent: cra.group))
        cra.move(cra.c, to: inner)
        #expect(cra.send(refused: [cra.c]) == .init(add: [cra.c]))
        _ = cra.hear([cra.a, cra.b, cra.c])
        _ = cra.hear([cra.a, cra.b])
        #expect(cra.items[cra.c]?.parentID == inner)
        cra.closePage(of: cra.c)
        cra.asleep = []
        #expect(cra.send() == nil)
    }

    /// The last tab the extension had is dragged out, which closes its group, while the sidebar group holds an Easel: the
    /// group stays, as the person's, and no longer the extension's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aGroupThatClosesLeavesATabTheEngineDidNotTakeInTheSidebarGroup() {
        let cra = Sidebar()
        cra.move(cra.c, to: cra.group)
        _ = cra.send(refused: [cra.c])
        cra.move(cra.a, to: cra.today)
        cra.move(cra.b, to: cra.today)
        #expect(cra.send() == .init(remove: [cra.a, cra.b]))
        #expect(cra.hear(title: "", color: 0, []) == .init(link: nil))
        #expect(cra.items[cra.c]?.parentID == cra.group)
    }

    // MARK: Conflicts and colors

    /// The person's change that is not sent yet wins over one the extension makes in the same moment. Once the engine has
    /// it, the last change wins.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func theLastChangeWins() {
        let cra = Sidebar()
        cra.items[cra.group]!.title = "Mine"
        cra.items[cra.group]!.groupColor = .purple
        cra.move(cra.b, to: cra.today)
        _ = cra.hear(title: "Done", color: 4, [cra.a, cra.b, cra.c])
        #expect(cra.name == "Mine" && cra.color == .purple)
        #expect(cra.items[cra.group]!.children == [cra.a, cra.c])
        #expect(cra.send() == .init(title: "Mine", color: 6, remove: [cra.b]))
        _ = cra.hear(title: "Later", color: 2, [cra.a, cra.c])
        #expect(cra.name == "Later" && cra.color == .red)
        #expect(cra.send() == nil)
        // The person's again, the same as before the extension's.
        cra.items[cra.group]!.title = "Mine"
        cra.items[cra.group]!.groupColor = .purple
        #expect(cra.send() == .init(title: "Mine", color: 6))
    }

    /// A custom color stays the person's when the engine tells of the Chromium color it got for it, and when the extension
    /// changes something else. A color the extension picks then replaces it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aCustomColorSurvivesItsOwnEcho() {
        let cra = Sidebar()
        cra.items[cra.group]!.groupColor = .custom(0x12A5A8)
        #expect(cra.send() == .init(color: 7))
        _ = cra.hear(color: 7, [cra.a, cra.b])
        _ = cra.hear(title: "Done", color: 7, [cra.a])
        #expect(cra.color == .custom(0x12A5A8) && cra.name == "Done")
        #expect(cra.send() == nil)
        _ = cra.hear(title: "Done", color: 1, [cra.a])
        #expect(cra.color == .blue)
    }

    /// A color removed sends the one the group draws then: neutral, or the color of the group around it, as that changes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aRemovedColorSendsTheOneTheGroupDraws() {
        let cra = Sidebar()
        cra.items[cra.group]!.groupColor = nil
        #expect(cra.send() == .init(color: 0))
        let around = cra.add(.folder("Work", parent: cra.today))
        cra.items[around]!.groupColor = .green
        cra.move(cra.group, to: around)
        #expect(cra.send() == .init(color: 4))
        cra.items[around]!.groupColor = .red
        #expect(cra.send() == .init(color: 2))
    }

    /// A tab counts for the nearest of the engine's groups around it: one group moved inside another keeps its own tabs.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aGroupInsideAnotherKeepsItsOwnTabs() {
        let cra = Sidebar()
        let other = cra.add(.folder("Codex", parent: cra.today))
        let d = cra.add(.tab("https://d.example", parent: other))
        cra.linked.insert(other)
        cra.move(other, to: cra.group)
        #expect(cra.send() == nil)
        cra.move(d, to: cra.group)
        #expect(cra.send() == .init(add: [d]))
        cra.move(d, to: other)
        #expect(cra.send() == .init(remove: [d]))
    }

    /// The extension takes a tab out of a group inside another extension's group, asleep or not, or closes that inner group:
    /// the tabs land in the outer one, which nobody dragged them into, so they do not join its engine group. One the person
    /// dragged there before the look still does, and so does a landed one the person takes out and drags in again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"), arguments: [false, true])
    func aTabTheExtensionLeavesInAnOuterGroupDoesNotJoinIt(closes: Bool) {
        let cra = Sidebar()
        let inner = cra.add(.folder("Codex", parent: cra.group))
        let d = cra.add(.tab("https://d.example", parent: inner)), e = cra.add(.tab("https://e.example", parent: inner))
        cra.linked.insert(inner)
        #expect(cra.send() == nil)
        cra.move(cra.c, to: cra.group)
        cra.asleep = [e]
        let before = EngineTabGroup.inside(cra.link, linked: cra.linked, item: { cra.items[$0] })
        #expect(before == [cra.a, cra.b, cra.c])
        // As EngineTabGroups applies it: out of the inner group, or the inner group gone with its tabs in its place.
        for t in closes ? [d, e] : [d] { cra.move(t, to: cra.group) }
        if closes {
            cra.linked.remove(inner)
            cra.remove(inner)
        }
        cra.link = EngineTabGroup.landed(cra.link, before: before, linked: cra.linked, item: { cra.items[$0] })
        #expect(cra.send() == .init(add: [cra.c]))
        cra.asleep = []
        #expect(cra.send() == nil)
        cra.move(d, to: cra.today)
        #expect(cra.send() == nil, "it was never in the engine's group")
        cra.move(d, to: cra.group)
        #expect(cra.send() == .init(add: [d]))
    }

    /// What sync brings from another Mac is not sent: a tab whose place there won, a tab it put in the group, a name and a
    /// color. What the person changes after it is.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func whatSyncBringsIsNotSent() {
        let cra = Sidebar()
        cra.move(cra.a, to: cra.today)
        cra.move(cra.c, to: cra.group)
        cra.items[cra.group]!.title = "Theirs"
        cra.items[cra.group]!.groupColor = nil
        cra.link = EngineTabGroup.restarted(cra.link, linked: cra.linked, item: { cra.items[$0] }, hasPage: { _ in true })
        #expect(cra.send() == nil)
        #expect(cra.link.tabs == [cra.a, cra.b], "the engine's group is as it was")
        cra.items[cra.group]!.title = "Mine"
        cra.items[cra.group]!.groupColor = .red
        cra.move(cra.b, to: cra.today)
        #expect(cra.send() == .init(title: "Mine", color: 2, remove: [cra.b]))
    }

    /// The Chromium color of each of Dia's 8 is one Cra shows as that color again. A custom color takes the nearest in hue,
    /// round the end of the circle too, and a grey takes grey.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2622"))
    func aGroupsColorHasANearestChromiumColor() {
        for color in GroupColor.dias { #expect(GroupColor(GroupColor.Chromium(nearest: color)) == color) }
        let custom: [(UInt32, GroupColor.Chromium)] = [(0xFF0000, .red), (0xFF8A00, .orange), (0xFFC800, .yellow), (0x4AC925, .green),
                                                      (0x12A5A8, .cyan), (0x0000FF, .blue), (0x8A2BE2, .purple), (0xFF69B4, .pink),
                                                      (0xBD556B, .pink), (0x808080, .grey)]
        for (hex, color) in custom { #expect(GroupColor.Chromium(nearest: .custom(hex)) == color, "\(String(hex, radix: 16))") }
    }
}
