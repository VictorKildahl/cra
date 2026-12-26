import CraCore
import Foundation
import Testing

/// Open folders on cards: what a move does to a group, and the groups a person makes from a tab's menu.
struct TabGroupEditsTests {
    @Test func contextualFolderActionsUseTheirOwnTranslations() {
        let french = L10nCatalog(language: "fr", strings: ["Share Folder…": "Partager le dossier…",
                                                            "Create Group": "Créer un groupe",
                                                            "Export “%@” into Folder": "Exporter « %@ » dans un dossier"])
        L10n.using(french) {
            #expect(TabGroupEdits.shareRow(cards: false) == "Partager le dossier…")
            #expect(TabGroupEdits.createFolderHelp(cards: true) == "Créer un groupe")
            #expect(TabGroupEdits.createFolderHelp(cards: false) == "Create Folder")
            #expect(TabGroupEdits.exportRow(cards: false, space: "Travail") == "Exporter « Travail » dans un dossier")
            #expect(TabGroupEdits.exportRow(cards: true, space: "Travail") == "Export “Travail” into Group")
        }
        // A language that has only the old sentence and its word keeps them.
        let older = L10nCatalog(language: "xx", strings: ["Share %@…": "Teile %@ …", "Create %@": "%@ anlegen", "Export “%@” into %@": "„%@“ nach %@", "Folder": "Ordner", "Group": "Gruppe"])
        L10n.using(older) {
            #expect(TabGroupEdits.shareRow(cards: false) == "Teile Ordner …")
            #expect(TabGroupEdits.createFolderHelp(cards: true) == "Gruppe anlegen")
            #expect(TabGroupEdits.exportRow(cards: false, space: "Büro") == "„Büro“ nach Ordner")
        }
    }

    let space = UUID()

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    /// Arc unpacks a folder moved into Today, but not a Tidy Tabs group or a ⌘-click group; on cards none unpacks, as
    /// Dia's groups live in Today. A tab is no folder, so it never unpacks. #1405 asked for folders in Today: Arc keeps
    /// them in Pinned, and Open folders on cards is where Cra has them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1405"))
    func aGroupInTodayStaysOnCards() {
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

    /// A loose Today tab or a pinned one: a group in its place, named the lowest free "Group N". On cards that makes a
    /// group in Today (#1405).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1405"))
    func aNewGroupTakesTheTabsPlace() {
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

    /// A pane of a split (#1338): the group goes in the split's place and takes the whole split, as one row, in Today, in
    /// Pinned and inside a group. The split's own id does the same.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1338"))
    func aPaneOfASplitGetsAGroupInTheSplitsPlace() {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var split = SidebarItem.split(parent: today.id), pinnedSplit = SidebarItem.split(parent: pinned.id)
        var work = SidebarItem.folder("Work", parent: today.id)
        var inner = SidebarItem.split(parent: work.id)
        let a = SidebarItem.tab("https://a.example", parent: today.id)
        let left = SidebarItem.tab("https://left.example", parent: split.id), right = SidebarItem.tab("https://right.example", parent: split.id)
        let pp = SidebarItem.tab("https://pp.example", parent: pinnedSplit.id), w = SidebarItem.tab("https://w.example", parent: inner.id)
        split.children = [left.id, right.id]
        pinnedSplit.children = [pp.id]
        inner.children = [w.id]
        work.children = [inner.id]
        pinned.children = [pinnedSplit.id]
        today.children = [a.id, split.id, work.id]
        let all = lookup([pinned, today, split, pinnedSplit, work, inner, a, left, right, pp, w])
        for id in [left.id, right.id, split.id] {
            #expect(TabGroupEdits.newGroup(with: id, item: all, folderTitles: ["Work"]) == .init(parent: today.id, index: 1, name: "Group 1"))
        }
        #expect(TabGroupEdits.newGroup(with: pp.id, item: all, folderTitles: []) == .init(parent: pinned.id, index: 0, name: "Group 1"))
        #expect(TabGroupEdits.newGroup(with: w.id, item: all, folderTitles: ["Work"]) == .init(parent: work.id, index: 0, name: "Group 1"))
    }

    /// A favorite, a tab in a live folder or in a Tidy Tabs group, a split there and its panes, and anything but a tab or a
    /// split: no group.
    @Test func noGroupWhereNoneCanGo() {
        var favorites = SidebarItem.container(.favorites(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        var today = SidebarItem.container(.today(spaceID: space))
        let favorite = SidebarItem.tab("https://f.example", parent: favorites.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let pr = SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id)
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        let read = SidebarItem.tab("https://read.example", parent: tidy.id)
        var split = SidebarItem.split(parent: tidy.id)
        let pane = SidebarItem.tab("https://pane.example", parent: split.id)
        favorites.children = [favorite.id]
        split.children = [pane.id]
        live.children = [pr.id]
        tidy.children = [read.id, split.id]
        pinned.children = [live.id]
        today.children = [tidy.id]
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

    /// On cards a group below the line closes whole: its ✕, Close and ⌘W on its last tab write a header ✕'s record, so the
    /// first ⇧⌘T brings back the group, the group inside it and every tab at once, as in Dia. A pinned group's Delete, and
    /// Delete Folder with cards off, write Delete Folder's record: the first ⇧⌘T brings back the folders and no tab (#1207).
    @Test func aGroupBelowTheLineClosesWholeOnCards() {
        #expect(TabGroupEdits.closesWhole(belowLine: true, cards: true))
        #expect(!TabGroupEdits.closesWhole(belowLine: false, cards: true))
        for belowLine in [true, false] { #expect(!TabGroupEdits.closesWhole(belowLine: belowLine, cards: false)) }

        var today = SidebarItem.container(.today(spaceID: space))
        let pinned = SidebarItem.container(.pinned(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id), museums = SidebarItem.folder("Museums", parent: trip.id)
        let hotel = SidebarItem.tab("https://hotel.example", parent: trip.id)
        let museum = SidebarItem.tab("https://museum.example", parent: museums.id)
        museums.children = [museum.id]
        trip.children = [hotel.id, museums.id]
        today.children = [trip.id]
        var after = today
        after.children = []
        func firstPress(belowLine: Bool, cards: Bool) -> ReopenClosedGroup.Reopened? {
            let deleting = !TabGroupEdits.closesWhole(belowLine: belowLine, cards: cards)
            let before = lookup([today, pinned, trip, museums, hotel, museum])
            guard let record = ReopenClosedGroup.closing(trip.id, deleting: deleting, item: before, isOpen: { _ in true })
            else { return nil }
            return ReopenClosedGroup.next(record, tab: hotel.id, undo: false, today: today.id, pinned: pinned.id,
                                          item: lookup([after, pinned]), inSpace: { _ in true }, inArchive: { _ in true })
        }
        let closed = firstPress(belowLine: true, cards: true)
        #expect(closed?.frames.map(\.id) == [trip.id, museums.id])
        #expect(closed?.rows == [hotel.id: trip.id, museum.id: museums.id], "every tab with the first press")
        #expect(closed?.top == [trip.id] && closed?.parent == today.id && closed?.index == 0)
        for (belowLine, cards) in [(false, true), (true, false)] {
            let deleted = firstPress(belowLine: belowLine, cards: cards)
            #expect(deleted?.frames.map(\.id) == [trip.id, museums.id])
            #expect(deleted?.rows.isEmpty == true, "Delete Folder: the folders first, no tab")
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

    /// ⌘W on a group's last tab takes the group, and the group around it that then holds nothing, inner one first; a
    /// group with another tab stays, also one whose split keeps a pane. A ⌘-click group goes at one tab of its own, and a
    /// live folder fills itself, so ⌘W takes neither; a loose tab takes nothing.
    @Test func commandWTakesTheGroupsWhoseLastTabItIs() {
        var today = SidebarItem.container(.today(spaceID: space))
        var outer = SidebarItem.folder("Outer", parent: today.id), inner = SidebarItem.folder("Inner", parent: outer.id)
        var kept = SidebarItem.folder("Kept", parent: today.id), split = SidebarItem.split(parent: kept.id)
        var holder = SidebarItem.folder("Holder", parent: today.id)
        let empty = SidebarItem.folder("Empty", parent: holder.id)
        var links = SidebarItem.folder("Group 1", parent: today.id)
        links.linkGroup = true
        var live = SidebarItem.folder("Pull Requests", parent: today.id)
        live.liveFolder = LiveFolderData()
        let i0 = SidebarItem.tab("https://i0.example", parent: inner.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: split.id), p1 = SidebarItem.tab("https://p1.example", parent: split.id)
        let h0 = SidebarItem.tab("https://h0.example", parent: holder.id), l0 = SidebarItem.tab("https://l0.example", parent: links.id)
        let pr = SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id)
        let loose = SidebarItem.tab("https://loose.example", parent: today.id)
        inner.children = [i0.id]
        outer.children = [inner.id]
        split.children = [p0.id, p1.id]
        kept.children = [split.id]
        holder.children = [empty.id, h0.id]
        links.children = [l0.id]
        live.children = [pr.id]
        today.children = [outer.id, kept.id, holder.id, links.id, live.id, loose.id]
        var items = [today, outer, inner, kept, split, holder, empty, links, live, i0, p0, p1, h0, l0, pr, loose]
        #expect(TabGroupEdits.goneWithCommandW(i0.id, item: lookup(items)) == [inner.id, outer.id])
        #expect(TabGroupEdits.goneWithCommandW(p0.id, item: lookup(items)).isEmpty, "a pane left keeps Kept")
        #expect(TabGroupEdits.goneWithCommandW(h0.id, item: lookup(items)).isEmpty, "Empty, beside the tab, keeps Holder")
        #expect(TabGroupEdits.goneWithCommandW(l0.id, item: lookup(items)).isEmpty)
        #expect(TabGroupEdits.goneWithCommandW(pr.id, item: lookup(items)).isEmpty)
        #expect(TabGroupEdits.goneWithCommandW(loose.id, item: lookup(items)).isEmpty)
        #expect(TabGroupEdits.goneWithCommandW(outer.id, item: lookup(items)).isEmpty, "a group is no tab")

        let o0 = SidebarItem.tab("https://o0.example", parent: outer.id)
        outer.children = [inner.id, o0.id]
        items = items.filter { $0.id != outer.id } + [outer, o0]
        #expect(TabGroupEdits.goneWithCommandW(i0.id, item: lookup(items)) == [inner.id], "Outer keeps its other tab")

        let sibling = SidebarItem.folder("Sibling", parent: outer.id)
        outer.children = [inner.id, sibling.id]
        items = items.filter { $0.id != outer.id && $0.id != o0.id } + [outer, sibling]
        #expect(TabGroupEdits.goneWithCommandW(i0.id, item: lookup(items)) == [inner.id], "an empty group beside Inner keeps Outer")
    }

    /// A live folder is content, empty too: ⌘W on the one tab of a group that also holds an empty live folder takes no
    /// group, so the live folder keeps its source, filters and hidden items, which removing it would lose unarchived.
    @Test func commandWLeavesAGroupThatHoldsALiveFolder() {
        var today = SidebarItem.container(.today(spaceID: space))
        var outer = SidebarItem.folder("Outer", parent: today.id), work = SidebarItem.folder("Work", parent: outer.id)
        var live = SidebarItem.folder("Pull Requests", parent: work.id)
        live.liveFolder = LiveFolderData()
        let w0 = SidebarItem.tab("https://w0.example", parent: work.id)
        work.children = [w0.id, live.id]
        outer.children = [work.id]
        today.children = [outer.id]
        #expect(TabGroupEdits.goneWithCommandW(w0.id, item: lookup([today, outer, work, live, w0])).isEmpty)
    }

    /// ⌘W takes only Today's groups. A pinned tab that ⌘W archives, picked with a Today tab, leaves its pinned group, a
    /// group inside one too, because a pinned group goes only by Delete; a folder in favorites stays as well.
    @Test func commandWTakesNoPinnedGroup() {
        var favorites = SidebarItem.container(.favorites(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        var project = SidebarItem.folder("Project", parent: pinned.id), inner = SidebarItem.folder("Group 1", parent: project.id)
        var saved = SidebarItem.folder("Saved", parent: favorites.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: project.id), i0 = SidebarItem.tab("https://i0.example", parent: inner.id)
        let f0 = SidebarItem.tab("https://f0.example", parent: saved.id)
        inner.children = [i0.id]
        saved.children = [f0.id]
        favorites.children = [saved.id]
        project.children = [p0.id]
        pinned.children = [project.id]
        var all = [favorites, pinned, project, inner, saved, p0, i0, f0]
        #expect(TabGroupEdits.goneWithCommandW(p0.id, item: lookup(all)).isEmpty, "a pinned group goes only by Delete")
        #expect(TabGroupEdits.goneWithCommandW(f0.id, item: lookup(all)).isEmpty, "a folder in favorites stays")
        project.children = [inner.id]
        all = all.filter { $0.id != project.id } + [project]
        #expect(TabGroupEdits.goneWithCommandW(i0.id, item: lookup(all)).isEmpty, "and a group inside a pinned group")
    }

    /// New Group with N Tabs on picked tabs (#356), where Arc's New Folder puts a folder at the top of Pinned: the group
    /// goes in the place of the first pick in Today, also with pinned picks before it, and inside a group there; with
    /// every pick pinned, in the first pick's place in Pinned, in a folder there too. A pick in a Tidy Tabs group, a split
    /// or a live folder, at any depth in it, gives the group the place of that row, as none of them holds a group.
    @Test func pickedTabsGetAGroupInTheFirstTodayPicksPlace() {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var work = SidebarItem.folder("Work", parent: pinned.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        var inLive = SidebarItem.folder("Hidden", parent: live.id)
        var trip = SidebarItem.folder("Trip", parent: today.id)
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        var split = SidebarItem.split(parent: today.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: pinned.id), p1 = SidebarItem.tab("https://p1.example", parent: pinned.id)
        let w = SidebarItem.tab("https://w.example", parent: work.id)
        let pr = SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id), hidden = SidebarItem.tab("https://h.example", parent: inLive.id)
        let a = SidebarItem.tab("https://a.example", parent: today.id), b = SidebarItem.tab("https://b.example", parent: today.id)
        let t0 = SidebarItem.tab("https://t0.example", parent: trip.id), t1 = SidebarItem.tab("https://t1.example", parent: trip.id)
        let read = SidebarItem.tab("https://read.example", parent: tidy.id), pane = SidebarItem.tab("https://pane.example", parent: split.id)
        pinned.children = [p0.id, work.id, p1.id, live.id]
        work.children = [w.id]
        live.children = [pr.id, inLive.id]
        inLive.children = [hidden.id]
        today.children = [tidy.id, a.id, trip.id, split.id, b.id]
        trip.children = [t0.id, t1.id]
        tidy.children = [read.id]
        split.children = [pane.id]
        let all = lookup([pinned, today, work, live, inLive, trip, tidy, split, p0, p1, w, pr, hidden, a, b, t0, t1, read, pane])
        func place(_ picks: [SidebarItem], taken: Set<String> = ["Work", "Trip"]) -> TabGroupEdits.NewGroup? {
            TabGroupEdits.newGroup(with: picks.map(\.id), item: all, folderTitles: taken)
        }
        #expect(place([a, b]) == .init(parent: today.id, index: 1, name: "Group 1"), "Today picks: the first one's place")
        #expect(place([p0, w, a, b]) == .init(parent: today.id, index: 1, name: "Group 1"), "pinned picks before them: in Today still")
        #expect(place([p1, t1, b]) == .init(parent: trip.id, index: 1, name: "Group 1"), "the first Today pick in a group: inside it")
        #expect(place([a], taken: ["Group 1", "Group 2"]) == .init(parent: today.id, index: 1, name: "Group 3"), "named as New Group with Tab names one")
        #expect(place([p0, p1]) == .init(parent: pinned.id, index: 0, name: "Group 1"), "every pick pinned: in Pinned")
        #expect(place([w, p1]) == .init(parent: work.id, index: 0, name: "Group 1"), "in a pinned folder too")
        #expect(place([read, b]) == .init(parent: today.id, index: 0, name: "Group 1"), "a pick in a Tidy Tabs group: that group's place")
        #expect(place([pane, b]) == .init(parent: today.id, index: 3, name: "Group 1"), "a pane: its split's place")
        #expect(place([pr, hidden]) == .init(parent: pinned.id, index: 3, name: "Group 1"), "a pick in a live folder: the live folder's place")
        #expect(place([hidden]) == .init(parent: pinned.id, index: 3, name: "Group 1"), "and from a folder in a live folder")
    }

    /// No pick, a favorite, a folder or an unknown id: no group, as a favorite gets none from New Group with Tab.
    @Test func noGroupForPicksWhereNoneCanGo() {
        var favorites = SidebarItem.container(.favorites(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        let favorite = SidebarItem.tab("https://f.example", parent: favorites.id)
        let trip = SidebarItem.folder("Trip", parent: today.id)
        favorites.children = [favorite.id]
        today.children = [trip.id]
        let all = lookup([favorites, today, favorite, trip])
        for picks in [[], [favorite.id], [trip.id], [today.id], [UUID()]] {
            #expect(TabGroupEdits.newGroup(with: picks, item: all, folderTitles: []) == nil)
        }
    }

    /// New Folder in the + menu, the Tabs menu, a space's menu and the command bar: on cards it reads New Group and makes
    /// an empty group at the top of Today, named as New Group with Tab names one; with cards off it is Arc's New Folder.
    /// Every other command keeps its name, and every row that names the container says Group.
    @Test func newFolderIsNewGroupInTodayOnCards() {
        let today = UUID()
        #expect(TabGroupEdits.newGroup(inToday: today, folderTitles: ["Work", "Group 1"]) == .init(parent: today, index: 0, name: "Group 2"))
        #expect(TabGroupEdits.newGroup(inToday: today, folderTitles: []) == .init(parent: today, index: 0, name: "Group 1"))
        #expect(TabGroupEdits.commandName("newFolder", name: "New Folder", cards: true) == "New Group")
        #expect(TabGroupEdits.commandName("newFolder", name: "New Folder", cards: false) == "New Folder")
        for (id, name) in [("newSpace", "New Space…"), ("newTab", "New Tab…"), ("newGroupWithTab", "New Group with Tab")] {
            #expect(TabGroupEdits.commandName(id, name: name, cards: true) == name, "\(id) keeps its name")
        }
        #expect(TabGroupEdits.containerName(cards: true) == "Group" && TabGroupEdits.containerName(cards: false) == "Folder")
    }

    /// The sidebar as the store edits it for New Group with Tab and New Group with N Tabs: the group in its place, then each
    /// tab moved to its end, the list it left as moveItem and touch leave it. A split down to one pane goes and that pane
    /// takes its place, an emptied Tidy Tabs group goes, a ⌘-click group at one tab goes and that tab takes its place, a
    /// tab out of a live folder is hidden there.
    static func editing(_ item: SidebarItem, _ change: (inout TabData) -> Void) -> SidebarItem {
        guard var tab = item.tab else { return item }
        change(&tab)
        var it = item
        it.data = .tab(tab)
        return it
    }

    struct Sidebar {
        var items: [UUID: SidebarItem]

        init(_ all: [SidebarItem]) { items = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }) }

        func item(_ id: UUID) -> SidebarItem? { items[id] }

        mutating func makeGroup(_ place: TabGroupEdits.NewGroup, holding tabs: [UUID]) -> UUID {
            let group = SidebarItem.folder(place.name, parent: place.parent)
            items[group.id] = group
            items[place.parent]?.children.insert(group.id, at: place.index)
            for tab in tabs {
                guard let from = items[tab]?.parentID else { continue }
                items[from]?.children.removeAll { $0 == tab }
                if var live = items[from]?.liveFolder, let url = items[tab]?.tab?.liveItemURL, var t = items[tab]?.tab {
                    live.hiddenItems.append(url)
                    items[from]?.liveFolder = live
                    t.liveItemURL = nil
                    t.liveSubtitle = nil
                    items[tab]?.data = .tab(t)
                }
                items[tab]?.parentID = group.id
                items[group.id]?.children.append(tab)
                guard let list = items[from], let p = list.parentID, let at = items[p]?.children.firstIndex(of: from),
                      (list.isSplit && list.children.count <= 1) || (list.isTabGroup && list.children.isEmpty) || LinkGroupFolder.dissolves(list)
                else { continue }
                items[p]?.children.remove(at: at)
                items[p]?.children.insert(contentsOf: list.children, at: at)
                for c in list.children { items[c]?.parentID = p }
                items[from] = nil
            }
            return group.id
        }

        mutating func editTab(_ id: UUID, _ change: (inout TabData) -> Void) {
            items[id] = items[id].map { TabGroupEditsTests.editing($0, change) }
        }

        mutating func put(_ back: [UUID: SidebarItem], removing group: UUID) {
            for (id, it) in back { items[id] = it }
            items[group] = nil
        }
    }

    /// ⌘Z right after New Group with N Tabs: the group goes and every tab is back in its place and its list,
    /// the sidebar as it was. A pinned tab is back in Pinned with the page it is pinned to, though it went on to another
    /// page meanwhile; a tab from a live folder is its item there again. An emptied Tidy Tabs group, a split down to one
    /// pane and a ⌘-click group down to one tab come back in their places with their rows. The group's new name stays out
    /// of it, as it goes.
    @Test func commandZTakesBackANewGroupItsTabsBackInTheirPlaces() throws {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var work = SidebarItem.folder("Work", parent: pinned.id), live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id), link = SidebarItem.folder("Group 1", parent: today.id)
        link.linkGroup = true
        var split = SidebarItem.split(parent: today.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: pinned.id), w = SidebarItem.tab("https://w.example", parent: work.id)
        let p1 = Self.editing(SidebarItem.tab("https://p1.example", parent: pinned.id)) { $0.homeTitle = "P1" }
        let pr = Self.editing(SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id)) {
            $0.liveItemURL = "https://github.com/a/b/pull/1"
            $0.liveSubtitle = "a/b#1"
        }
        let r = SidebarItem.tab("https://r.example", parent: tidy.id), a = SidebarItem.tab("https://a.example", parent: today.id)
        let l1 = SidebarItem.tab("https://l1.example", parent: link.id), l2 = SidebarItem.tab("https://l2.example", parent: link.id)
        let x = SidebarItem.tab("https://x.example", parent: split.id), y = SidebarItem.tab("https://y.example", parent: split.id)
        let b = SidebarItem.tab("https://b.example", parent: today.id)
        var panes = SplitData()
        panes.widthFactors = [x.id: 0.3, y.id: 0.7]
        panes.focusTabID = y.id
        split.data = .split(panes)
        pinned.children = [p0.id, work.id, p1.id, live.id]
        work.children = [w.id]
        live.children = [pr.id]
        today.children = [tidy.id, a.id, link.id, split.id, b.id]
        tidy.children = [r.id]
        link.children = [l1.id, l2.id]
        split.children = [x.id, y.id]
        let was = Sidebar([pinned, today, work, live, tidy, link, split, p0, w, p1, pr, r, a, l1, l2, x, y, b])

        var sidebar = was
        let picks = [p1.id, pr.id, r.id, a.id, l2.id, x.id, b.id]
        let place = try #require(TabGroupEdits.newGroup(with: picks, item: sidebar.item, folderTitles: ["Work", "Group 1"]))
        let before = TabGroupEdits.beforeGroup(of: picks, item: sidebar.item, isOpen: { $0 == link.id || $0 == work.id })
        let group = sidebar.makeGroup(place, holding: picks)
        #expect(sidebar.items[today.id]?.children == [group, l1.id, y.id] && sidebar.items[pinned.id]?.children == [p0.id, work.id, live.id],
                "set up: the group in the Tidy Tabs group's place, Reading, the split and Group 1 gone with their last picks")
        let made = try #require(TabGroupEdits.made(group, before: before, item: sidebar.item))
        #expect(made.tabs == picks && made.before.open == [link.id], "the group's tabs, and which groups around them were open")

        // Meanwhile the group gets its name, and p1, a Today tab now, goes on to another page.
        sidebar.items[group]?.title = "Trip"
        sidebar.items[group]?.groupColor = .blue
        sidebar.editTab(p1.id) {
            $0.url = "https://p1.example/next"
            $0.savedURL = "https://p1.example/next"
        }
        let back = try #require(TabGroupEdits.unmade(made, item: sidebar.item), "⌘Z right after takes the group back")
        sidebar.put(back, removing: group)
        var expected = was
        expected.editTab(p1.id) { $0.url = "https://p1.example/next" }
        #expect(sidebar.items == expected.items, "the sidebar as it was, p1 on its new page")
        #expect(sidebar.items[p1.id]?.tab?.savedURL == "https://p1.example" && sidebar.items[p1.id]?.tab?.homeTitle == "P1",
                "p1 back in Pinned, pinned to its page")
        #expect(sidebar.items[pr.id]?.tab?.liveItemURL == pr.tab?.liveItemURL && sidebar.items[live.id]?.liveFolder?.hiddenItems == [],
                "pr its pull request's item again, and not hidden")
        #expect(sidebar.items[link.id]?.isLinkGroup == true && sidebar.items[split.id]?.split == panes && sidebar.items[tidy.id]?.isTabGroup == true,
                "Group 1 a ⌘-click group, the split with its sizes, Reading a Tidy Tabs group")
    }

    /// ⌘Z right after New Group with Tab, on a tab of a ⌘-click group: the group made inside it goes, and the tab is back in
    /// its place there, the ⌘-click group as it was.
    @Test func commandZTakesBackANewGroupWithTab() throws {
        var today = SidebarItem.container(.today(spaceID: space)), link = SidebarItem.folder("Group 1", parent: today.id)
        link.linkGroup = true
        let a = SidebarItem.tab("https://a.example", parent: today.id)
        let l1 = SidebarItem.tab("https://l1.example", parent: link.id), l2 = SidebarItem.tab("https://l2.example", parent: link.id)
        today.children = [a.id, link.id]
        link.children = [l1.id, l2.id]
        let was = Sidebar([today, link, a, l1, l2])

        var sidebar = was
        let place = try #require(TabGroupEdits.newGroup(with: l2.id, item: sidebar.item, folderTitles: ["Group 1"]))
        let before = TabGroupEdits.beforeGroup(of: [l2.id], item: sidebar.item, isOpen: { _ in true })
        let group = sidebar.makeGroup(place, holding: [l2.id])
        #expect(sidebar.items[link.id]?.children == [l1.id, group], "set up: Group 2 in l2's place inside Group 1")
        let made = try #require(TabGroupEdits.made(group, before: before, item: sidebar.item))
        let back = try #require(TabGroupEdits.unmade(made, item: sidebar.item))
        sidebar.put(back, removing: group)
        #expect(sidebar.items == was.items, "Group 1 as it was, a ⌘-click group holding l1 and l2")
    }

    /// ⌘Z right after New Group with Tab on a pane of a split (#1338): the group goes, and the split is back in its place,
    /// whole, with its sizes. A pinned split's panes get back the pages they are pinned to, which the move into the group
    /// made their current pages.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1338"))
    func commandZTakesBackANewGroupWithTheWholeSplit() throws {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), split = SidebarItem.split(parent: pinned.id)
        let p = SidebarItem.tab("https://p.example", parent: pinned.id)
        let x = SidebarItem.tab("https://x.example", parent: split.id)
        let y = Self.editing(SidebarItem.tab("https://y.example/next", parent: split.id)) {
            $0.savedURL = "https://y.example"
            $0.homeTitle = "Y"
        }
        var panes = SplitData()
        panes.widthFactors = [x.id: 0.4, y.id: 0.6]
        panes.focusTabID = y.id
        split.data = .split(panes)
        pinned.children = [p.id, split.id]
        split.children = [x.id, y.id]
        let was = Sidebar([pinned, split, p, x, y])

        var sidebar = was
        let place = try #require(TabGroupEdits.newGroup(with: y.id, item: sidebar.item, folderTitles: []))
        let before = TabGroupEdits.beforeGroup(of: [split.id], item: sidebar.item, isOpen: { _ in false })
        let group = sidebar.makeGroup(place, holding: [split.id])
        sidebar.editTab(y.id) { $0.makeCurrentPageHome() }
        #expect(sidebar.items[pinned.id]?.children == [p.id, group] && sidebar.items[group]?.children == [split.id]
                && sidebar.items[split.id]?.children == [x.id, y.id], "set up: Group 1 in the split's place, holding the whole split")
        let made = try #require(TabGroupEdits.made(group, before: before, item: sidebar.item))
        let back = try #require(TabGroupEdits.unmade(made, item: sidebar.item))
        sidebar.put(back, removing: group)
        #expect(sidebar.items[split.id]?.parentID == pinned.id, "the split's row back in Pinned")
        #expect(sidebar.items == was.items, "the split back in its place, whole, with its sizes, y pinned to its page")
    }

    /// ⌘Z takes a new group back only right after: not once Today got a tab, the group's tabs changed, or the group went;
    /// the group's name and color may change meanwhile. A group that took no tab keeps no record.
    @Test func commandZTakesBackNoNewGroupOnceItsListsChanged() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        let a = SidebarItem.tab("https://a.example", parent: today.id), b = SidebarItem.tab("https://b.example", parent: today.id)
        today.children = [a.id, b.id]
        var sidebar = Sidebar([today, a, b])
        let place = try #require(TabGroupEdits.newGroup(with: [a.id, b.id], item: sidebar.item, folderTitles: []))
        let before = TabGroupEdits.beforeGroup(of: [a.id, b.id], item: sidebar.item, isOpen: { _ in false })
        let group = sidebar.makeGroup(place, holding: [a.id, b.id])
        let made = try #require(TabGroupEdits.made(group, before: before, item: sidebar.item))
        sidebar.items[group]?.groupColor = .green
        #expect(TabGroupEdits.unmade(made, item: sidebar.item) != nil, "a color changes nothing")

        var opened = sidebar
        let c = SidebarItem.tab("https://c.example", parent: today.id)
        opened.items[c.id] = c
        opened.items[today.id]?.children.insert(c.id, at: 0)
        #expect(TabGroupEdits.unmade(made, item: opened.item) == nil, "a tab opened in Today since")
        var moved = sidebar
        moved.items[group]?.children = [b.id, a.id]
        #expect(TabGroupEdits.unmade(made, item: moved.item) == nil, "the group's tabs moved since")
        var gone = sidebar
        gone.items[group] = nil
        #expect(TabGroupEdits.unmade(made, item: gone.item) == nil, "the group is gone")

        var empty = Sidebar([today, a, b])
        let none = empty.makeGroup(place, holding: [])
        #expect(TabGroupEdits.made(none, before: TabGroupEdits.beforeGroup(of: [], item: empty.item, isOpen: { _ in false }),
                                   item: empty.item) == nil, "a group with no tab")
    }

    /// ⌘Z in a name field: the group just made goes while its own field, which New Group opens, still holds its name; once
    /// a name is typed ⌘Z is the field's, and in any other field too.
    @Test func commandZInTheNameFieldTakesBackTheGroupUntilANameIsTyped() {
        let group = UUID(), other = UUID()
        #expect(TabGroupEdits.undoesFromNameField(renaming: group, typed: "Group 2", made: group, name: "Group 2"))
        #expect(!TabGroupEdits.undoesFromNameField(renaming: group, typed: "Trip", made: group, name: "Group 2"), "a name typed")
        #expect(!TabGroupEdits.undoesFromNameField(renaming: other, typed: "Work", made: group, name: "Group 2"), "another folder's field")
        #expect(!TabGroupEdits.undoesFromNameField(renaming: nil, typed: "Group 2", made: group, name: "Group 2"), "another field")
        #expect(!TabGroupEdits.undoesFromNameField(renaming: group, typed: "Group 2", made: nil, name: "Group 2"), "no group to take back")
    }

    /// On cards a group's menu is Dia's, in Dia's order, a pinned group's too, and opens with the color swatches; Arc's Icon
    /// Color ▸ is gone. New Group, which makes a group inside the group, follows New Tab in Group. A ⌘-click group's is a
    /// folder's. A Tidy Tabs group's leaves out the rows it can't take, New Group too, as it holds no group, and a live
    /// folder keeps a menu of its own under the swatches.
    @Test func theGroupMenuIsDiasOnCards() {
        let folder: [[TabGroupEdits.MenuRow]] = [[.color, .rename, .changeIcon], [.pin], [.newTabInGroup, .newGroup],
                                                 [.separateTabs, .duplicate], [.copyAllLinks, .shareGroup, .moveTo], [.remove]]
        #expect(TabGroupEdits.menu(.folder) == folder)
        #expect(TabGroupEdits.menu(.linkGroup) == folder)
        #expect(TabGroupEdits.menu(.tidyTabs)
                == [[.color, .pin], [.newTabInGroup], [.separateTabs, .duplicate], [.copyAllLinks, .shareGroup], [.remove]])
        #expect(TabGroupEdits.menu(.liveFolder) == [[.color]])
    }

    /// Unpin works unless a live folder is in the group, at any depth: a live folder never moves into Today.
    @Test func unpinStopsAtALiveFolder() {
        let pinned = SidebarItem.container(.pinned(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: pinned.id)
        var inner = SidebarItem.folder("Inner", parent: trip.id)
        var live = SidebarItem.folder("Pull Requests", parent: inner.id)
        live.liveFolder = LiveFolderData()
        let tab = SidebarItem.tab("https://a.example", parent: trip.id)
        trip.children = [tab.id, inner.id]
        inner.children = [live.id]
        let all = lookup([pinned, trip, inner, live, tab])
        #expect(!TabGroupEdits.canUnpin(trip.id, item: all), "a live folder two levels down")
        #expect(!TabGroupEdits.canUnpin(inner.id, item: all))
        inner.children = []
        #expect(TabGroupEdits.canUnpin(trip.id, item: lookup([pinned, trip, inner, tab])))
    }

    /// Duplicate on Trip: a copy of the group and of what it holds, in order, the live folder left out. A tab's copy is a
    /// new tab on its page with its name and icon, read; a split's keeps its sizes, grid and focus on the copies; a ⌘-click
    /// group's copy is a plain group.
    @Test func duplicateCopiesTheGroupAndWhatItHolds() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id)
        trip.folderSymbol = FolderSymbol.allCases.first
        trip.folderSystemSymbol = "airplane"
        trip.folderIcon = .white
        trip.groupColor = .rose
        trip.groupIconKey = "emoji:🧳"
        var tab = SidebarItem.tab("https://a.example/?utm_source=x", title: "A", parent: trip.id)
        tab.title = "Mine"
        tab.isUnread = true
        if var t = tab.tab {
            t.faviconKey = "a.example"
            t.customIconKey = "emoji:🍝"
            t.timeLastActiveAt = Date(timeIntervalSince1970: 1)
            tab.data = .tab(t)
        }
        var split = SidebarItem.split(parent: trip.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: split.id), p1 = SidebarItem.tab("https://p1.example", parent: split.id)
        var data = SplitData()
        data.orientation = .vertical
        data.widthFactors = [p0.id: 0.3, p1.id: 0.7]
        data.focusTabID = p1.id
        data.grid = SplitGridFactors(columns: [0.4, 0.6], rows: [0.5, 0.5])
        split.data = .split(data)
        split.children = [p0.id, p1.id]
        var inner = SidebarItem.folder("Group 1", parent: trip.id)
        inner.linkGroup = true
        let i0 = SidebarItem.tab("https://i0.example", parent: inner.id)
        inner.children = [i0.id]
        var live = SidebarItem.folder("Pull Requests", parent: trip.id)
        live.liveFolder = LiveFolderData()
        trip.children = [tab.id, split.id, live.id, inner.id]
        today.children = [trip.id]
        let all = lookup([today, trip, tab, split, p0, p1, inner, i0, live])
        let opener = UUID(), now = Date(timeIntervalSince1970: 1_000)

        let copy = try #require(TabGroupEdits.duplicate(trip.id, item: all, opener: opener, now: now))
        let byID = Dictionary(uniqueKeysWithValues: copy.items.map { ($0.id, $0) })
        #expect(copy.items.count == 7, "the group, the tab, the split and its two panes, the group inside and its tab; no live folder")
        #expect(Set(copy.items.map(\.id)).isDisjoint(with: [today.id, trip.id, tab.id, split.id, p0.id, p1.id, inner.id, i0.id, live.id]))
        #expect(copy.items.allSatisfy { $0.createdAt == now && copy.originals[$0.id] != nil })
        let group = try #require(byID[copy.group])
        #expect(group.parentID == today.id && group.title == "Trip" && group.isFolder && !group.isTabGroup && !group.isLinkGroup)
        #expect(group.folderSymbol == trip.folderSymbol && group.folderSystemSymbol == "airplane" && group.folderIcon == .white
                && group.groupColor == .rose && copy.icons[group.groupIconKey ?? ""] == "emoji:🧳", "the copy has the group's icon and color")
        #expect(group.children.map { copy.originals[$0] } == [tab.id, split.id, inner.id], "in order")
        #expect(group.children.allSatisfy { byID[$0]?.parentID == group.id })

        let tabCopy = try #require(byID[group.children[0]])
        let t = try #require(tabCopy.tab)
        #expect(tabCopy.title == "Mine" && t.url == "https://a.example/?utm_source=x" && t.savedURL == t.url && t.savedTitle == "A")
        #expect(t.faviconKey == "a.example" && t.activeTabBeforeCreationID == opener)
        #expect(t.customIconKey == nil, "Duplicate does not copy a custom icon")
        #expect(!tabCopy.isUnread && t.timeLastActiveAt == nil, "read and never visited, as Duplicate leaves a tab")

        let splitCopy = try #require(byID[group.children[1]]), s = try #require(splitCopy.split)
        let panes = splitCopy.children
        #expect(panes.map { copy.originals[$0] } == [p0.id, p1.id] && panes.allSatisfy { byID[$0]?.parentID == splitCopy.id })
        #expect(s.orientation == .vertical && s.focusTabID == panes[1] && s.widthFactors == [panes[0]: 0.3, panes[1]: 0.7])
        #expect(s.grid == SplitGridFactors(columns: [0.4, 0.6], rows: [0.5, 0.5]), "a grid split's copy keeps its sizes")

        let innerCopy = try #require(byID[group.children[2]])
        #expect(innerCopy.title == "Group 1" && !innerCopy.isLinkGroup && innerCopy.children.map { copy.originals[$0] } == [i0.id],
                "a ⌘-click group's copy is a plain group, so it stays with one tab")
    }

    /// Arc's folder menu has Duplicate (Arc 1.174, read over AX), and so does a plain folder's in Cra (#2081): a folder
    /// that is no group, with a folder in it, copies whole, names kept, nothing in it shared with the original.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2081"))
    func aPlainFolderDuplicatesWithItsSubfolders() throws {
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var projects = SidebarItem.folder("Projects", parent: pinned.id)
        projects.folderSystemSymbol = "folder"
        var template = SidebarItem.folder("Template", parent: projects.id)
        let a = SidebarItem.tab("https://a.example", parent: projects.id)
        let b = SidebarItem.tab("https://b.example", parent: template.id)
        template.children = [b.id]
        projects.children = [a.id, template.id]
        pinned.children = [projects.id]
        let copy = try #require(TabGroupEdits.duplicate(projects.id, item: lookup([pinned, projects, template, a, b]), opener: nil,
                                                        now: Date(timeIntervalSince1970: 1)))
        let byID = Dictionary(uniqueKeysWithValues: copy.items.map { ($0.id, $0) })
        let folder = try #require(byID[copy.group])
        #expect(folder.title == "Projects" && !folder.isTabGroup && folder.folderSystemSymbol == "folder")
        #expect(folder.children.map { copy.originals[$0] } == [a.id, template.id])
        let inner = try #require(byID[folder.children[1]])
        #expect(inner.title == "Template" && inner.isFolder && inner.children.map { copy.originals[$0] } == [b.id])
        #expect(byID[inner.children[0]]?.tab?.url == "https://b.example")
    }

    /// The icon picked with a group's Change Icon… on cards (`groupIconKey`) goes with its copy, as its color does, so the
    /// copy shows the same icon (GroupIcon.shown), not its first tab's. The copy gets a picture of its own under a new key
    /// of the same kind: a later pick on either group throws away only that group's picture (TabIconPicker.apply), not the
    /// one the other group shows.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1288"))
    func duplicateKeepsTheIconPickedWithChangeIcon() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id)
        trip.groupIconKey = "custom-emoji-trip"
        let tab = SidebarItem.tab("https://a.example", parent: trip.id)
        trip.children = [tab.id]
        today.children = [trip.id]
        let copy = try #require(TabGroupEdits.duplicate(trip.id, item: lookup([today, trip, tab]), opener: nil,
                                                        now: Date(timeIntervalSince1970: 0)))
        let group = try #require(copy.items.first { $0.id == copy.group })
        let key = try #require(group.groupIconKey)
        #expect(key != "custom-emoji-trip" && key.hasPrefix(TabCustomIcon.emojiPrefix), "a picture of its own, an emoji's")
        #expect(copy.icons == [key: "custom-emoji-trip"], "copied from the group's")
        let symbol = TabCustomIcon.copyKey(of: "custom-symbol-1"), picture = TabCustomIcon.copyKey(of: "custom-1")
        #expect(symbol.hasPrefix(TabCustomIcon.symbolPrefix) && symbol != "custom-symbol-1", "a symbol's too")
        #expect(picture.hasPrefix(TabCustomIcon.imagePrefix) && picture != "custom-1"
                && ![TabCustomIcon.emojiPrefix, TabCustomIcon.symbolPrefix].contains { picture.hasPrefix($0) }, "and a picture's")
    }

    /// The copy of a group an extension made, and of one inside it, is the person's: it shows no extension's icon (GroupIcon).
    @Test func aCopyOfAnExtensionsGroupIsNotTheExtensions() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var claude = SidebarItem.folder("Claude", parent: today.id)
        claude.groupMaker = "claude"
        var inner = SidebarItem.folder("Agent", parent: claude.id)
        inner.groupMaker = "claude"
        let tab = SidebarItem.tab("https://a.example", parent: inner.id)
        inner.children = [tab.id]
        claude.children = [inner.id]
        today.children = [claude.id]
        let copy = try #require(TabGroupEdits.duplicate(claude.id, item: lookup([today, claude, inner, tab]), opener: nil,
                                                        now: Date(timeIntervalSince1970: 0)))
        #expect(copy.items.count == 3 && copy.items.allSatisfy { $0.groupMaker == nil })
    }

    /// A grid split's column and row sizes (`SplitData.grid`) go with its copy, as its orientation and widths do, so the
    /// copy's grid is drawn at the same sizes, as Duplicate on the split itself leaves it (SidebarStore.duplicateSplit).
    @Test func duplicateKeepsAGridSplitsSizes() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id)
        var split = SidebarItem.split(parent: trip.id)
        let panes = (0..<4).map { SidebarItem.tab("https://p\($0).example", parent: split.id) }
        var data = SplitData()
        data.grid = SplitGridFactors(columns: [0.3, 0.7], rows: [0.6, 0.4])
        split.data = .split(data)
        split.children = panes.map(\.id)
        trip.children = [split.id]
        today.children = [trip.id]
        let copy = try #require(TabGroupEdits.duplicate(trip.id, item: lookup([today, trip, split] + panes), opener: nil,
                                                        now: Date(timeIntervalSince1970: 0)))
        let group = try #require(copy.items.first { $0.id == copy.group })
        let splitCopy = try #require(copy.items.first { $0.id == group.children.first })
        #expect(splitCopy.split?.grid == SplitGridFactors(columns: [0.3, 0.7], rows: [0.6, 0.4]))
    }

    /// Duplicating a group keeps each tab's container (`TabData.containerID`) across loose tabs, nested groups and split
    /// panes, matching `SidebarStore.duplicateTab` (#1535), while tabs without a container stay in the default profile.
    @Test func duplicateKeepsEachTabsContainerID() throws {
        let work = UUID(), banking = UUID()
        var today = SidebarItem.container(.today(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id)
        var inner = SidebarItem.folder("Accounts", parent: trip.id)
        var split = SidebarItem.split(parent: trip.id)

        let workTab = Self.editing(SidebarItem.tab("https://work.example", parent: trip.id)) { $0.containerID = work }
        let defaultTab = SidebarItem.tab("https://plain.example", parent: trip.id)
        let bankTab = Self.editing(SidebarItem.tab("https://bank.example", parent: inner.id)) { $0.containerID = banking }
        let paneWork = Self.editing(SidebarItem.tab("https://pw.example", parent: split.id)) { $0.containerID = work }
        let paneBank = Self.editing(SidebarItem.tab("https://pb.example", parent: split.id)) { $0.containerID = banking }
        let paneDefault = SidebarItem.tab("https://pd.example", parent: split.id)

        inner.children = [bankTab.id]
        split.children = [paneWork.id, paneBank.id, paneDefault.id]
        trip.children = [workTab.id, defaultTab.id, inner.id, split.id]
        today.children = [trip.id]

        let copy = try #require(TabGroupEdits.duplicate(
            trip.id,
            item: lookup([today, trip, inner, split, workTab, defaultTab, bankTab, paneWork, paneBank, paneDefault]),
            opener: nil,
            now: Date(timeIntervalSince1970: 0)
        ))
        let copiedByOriginal = Dictionary(uniqueKeysWithValues: copy.items.compactMap { item in
            copy.originals[item.id].map { ($0, item) }
        })
        #expect(copiedByOriginal[workTab.id]?.tab?.containerID == work)
        #expect(copiedByOriginal[defaultTab.id]?.tab?.containerID == nil)
        #expect(copiedByOriginal[bankTab.id]?.tab?.containerID == banking)
        #expect(copiedByOriginal[paneWork.id]?.tab?.containerID == work)
        #expect(copiedByOriginal[paneBank.id]?.tab?.containerID == banking)
        #expect(copiedByOriginal[paneDefault.id]?.tab?.containerID == nil)
    }

    /// Duplicating a group remaps stacked split layouts (`SplitData.stacks`: `lines`, `lineFactors`, `paneFactors`) to
    /// the copied pane IDs, inside nested groups as well, while leaving unstacked splits with `stacks == nil`.
    @Test func duplicateRemapsStackedSplitLayoutAndSizes() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id)
        var outerSplit = SidebarItem.split(parent: trip.id)
        let a = SidebarItem.tab("https://a.example", parent: outerSplit.id)
        let b = SidebarItem.tab("https://b.example", parent: outerSplit.id)
        let c = SidebarItem.tab("https://c.example", parent: outerSplit.id)
        var outerData = SplitData()
        outerData.orientation = .horizontal
        outerData.stacks = SplitStacks(lines: [[a.id, c.id], [b.id]], lineFactors: [0.35, 0.65], paneFactors: [a.id: 0.4, c.id: 0.6])
        outerSplit.data = .split(outerData)
        outerSplit.children = [a.id, c.id, b.id]

        var inner = SidebarItem.folder("Nested", parent: trip.id)
        var nestedSplit = SidebarItem.split(parent: inner.id)
        let d = SidebarItem.tab("https://d.example", parent: nestedSplit.id)
        let e = SidebarItem.tab("https://e.example", parent: nestedSplit.id)
        let f = SidebarItem.tab("https://f.example", parent: nestedSplit.id)
        var nestedData = SplitData()
        nestedData.orientation = .vertical
        nestedData.stacks = SplitStacks(lines: [[d.id, e.id], [f.id]], lineFactors: [0.25, 0.75], paneFactors: [d.id: 0.3, e.id: 0.7])
        nestedSplit.data = .split(nestedData)
        nestedSplit.children = [d.id, e.id, f.id]
        inner.children = [nestedSplit.id]

        var plainSplit = SidebarItem.split(parent: trip.id)
        let p0 = SidebarItem.tab("https://p0.example", parent: plainSplit.id)
        let p1 = SidebarItem.tab("https://p1.example", parent: plainSplit.id)
        plainSplit.children = [p0.id, p1.id]

        trip.children = [outerSplit.id, inner.id, plainSplit.id]
        today.children = [trip.id]

        let copy = try #require(TabGroupEdits.duplicate(
            trip.id,
            item: lookup([today, trip, outerSplit, a, b, c, inner, nestedSplit, d, e, f, plainSplit, p0, p1]),
            opener: nil,
            now: Date(timeIntervalSince1970: 0)
        ))
        let copiedByOriginal = Dictionary(uniqueKeysWithValues: copy.items.compactMap { item in
            copy.originals[item.id].map { ($0, item) }
        })
        let aCopy = try #require(copiedByOriginal[a.id]?.id)
        let bCopy = try #require(copiedByOriginal[b.id]?.id)
        let cCopy = try #require(copiedByOriginal[c.id]?.id)
        let outerSplitCopy = try #require(copiedByOriginal[outerSplit.id])
        #expect(outerSplitCopy.split?.stacks == SplitStacks(
            lines: [[aCopy, cCopy], [bCopy]],
            lineFactors: [0.35, 0.65],
            paneFactors: [aCopy: 0.4, cCopy: 0.6]
        ))
        #expect(SplitStacks.applies(outerSplitCopy.split?.stacks, ids: outerSplitCopy.children, enabled: true))

        let dCopy = try #require(copiedByOriginal[d.id]?.id)
        let eCopy = try #require(copiedByOriginal[e.id]?.id)
        let fCopy = try #require(copiedByOriginal[f.id]?.id)
        let nestedSplitCopy = try #require(copiedByOriginal[nestedSplit.id])
        #expect(nestedSplitCopy.split?.stacks == SplitStacks(
            lines: [[dCopy, eCopy], [fCopy]],
            lineFactors: [0.25, 0.75],
            paneFactors: [dCopy: 0.3, eCopy: 0.7]
        ))

        let plainSplitCopy = try #require(copiedByOriginal[plainSplit.id])
        #expect(plainSplitCopy.split?.stacks == nil)
    }

    /// Stale, duplicate or missing pane IDs and mismatched `lineFactors` in `SplitData.stacks` are pruned before remapping
    /// so surviving lines keep their relative `lineFactors` and copied panes are never lost.
    @Test func duplicatePrunesStaleAndMissingTabsInSplitStacks() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id)

        // 1. Stale tab inside a line and a wholly stale middle line drop cleanly with the middle line's factor.
        var staleSplit = SidebarItem.split(parent: trip.id)
        let a = SidebarItem.tab("https://a.example", parent: staleSplit.id)
        let b = SidebarItem.tab("https://b.example", parent: staleSplit.id)
        let c = SidebarItem.tab("https://c.example", parent: staleSplit.id)
        let staleInLine = UUID(), staleLine = UUID()
        var staleData = SplitData()
        staleData.stacks = SplitStacks(
            lines: [[a.id, staleInLine, c.id], [staleLine], [b.id]],
            lineFactors: [0.3, 0.2, 0.5],
            paneFactors: [a.id: 0.4, staleInLine: 0.1, c.id: 0.6, staleLine: 1.0]
        )
        staleSplit.data = .split(staleData)
        staleSplit.children = [a.id, c.id, b.id]

        // 2. Duplicate pane ID is deduplicated and a copied pane omitted from `lines` gets its own line with scaled factors.
        var missingSplit = SidebarItem.split(parent: trip.id)
        let m0 = SidebarItem.tab("https://m0.example", parent: missingSplit.id)
        let m1 = SidebarItem.tab("https://m1.example", parent: missingSplit.id)
        let m2 = SidebarItem.tab("https://m2.example", parent: missingSplit.id)
        let m3 = SidebarItem.tab("https://m3.example", parent: missingSplit.id)
        var missingData = SplitData()
        missingData.stacks = SplitStacks(
            lines: [[m0.id, m0.id, m1.id], [m2.id]],
            lineFactors: [0.4, 0.6],
            paneFactors: [m0.id: 0.25, m1.id: 0.75]
        )
        missingSplit.data = .split(missingData)
        missingSplit.children = [m0.id, m1.id, m2.id, m3.id]

        // 3. Mismatched `lineFactors` count clears to equal shares (`[]`) while keeping lines and `paneFactors`.
        var mismatchedSplit = SidebarItem.split(parent: trip.id)
        let x = SidebarItem.tab("https://x.example", parent: mismatchedSplit.id)
        let y = SidebarItem.tab("https://y.example", parent: mismatchedSplit.id)
        let z = SidebarItem.tab("https://z.example", parent: mismatchedSplit.id)
        var mismatchedData = SplitData()
        mismatchedData.stacks = SplitStacks(
            lines: [[x.id, y.id], [z.id]],
            lineFactors: [0.5],
            paneFactors: [x.id: 0.3, y.id: 0.7]
        )
        mismatchedSplit.data = .split(mismatchedData)
        mismatchedSplit.children = [x.id, y.id, z.id]

        trip.children = [staleSplit.id, missingSplit.id, mismatchedSplit.id]
        today.children = [trip.id]

        let copy = try #require(TabGroupEdits.duplicate(
            trip.id,
            item: lookup([today, trip, staleSplit, a, b, c, missingSplit, m0, m1, m2, m3, mismatchedSplit, x, y, z]),
            opener: nil,
            now: Date(timeIntervalSince1970: 0)
        ))
        let copiedByOriginal = Dictionary(uniqueKeysWithValues: copy.items.compactMap { item in
            copy.originals[item.id].map { ($0, item) }
        })

        let aCopy = try #require(copiedByOriginal[a.id]?.id)
        let bCopy = try #require(copiedByOriginal[b.id]?.id)
        let cCopy = try #require(copiedByOriginal[c.id]?.id)
        let staleStacks = try #require(copiedByOriginal[staleSplit.id]?.split?.stacks)
        #expect(staleStacks == SplitStacks(
            lines: [[aCopy, cCopy], [bCopy]],
            lineFactors: [0.3, 0.5],
            paneFactors: [aCopy: 0.4, cCopy: 0.6]
        ))

        let m0Copy = try #require(copiedByOriginal[m0.id]?.id)
        let m1Copy = try #require(copiedByOriginal[m1.id]?.id)
        let m2Copy = try #require(copiedByOriginal[m2.id]?.id)
        let m3Copy = try #require(copiedByOriginal[m3.id]?.id)
        let missingStacks = try #require(copiedByOriginal[missingSplit.id]?.split?.stacks)
        #expect(missingStacks.lines == [[m0Copy, m1Copy], [m2Copy], [m3Copy]])
        #expect(missingStacks.lineFactors.count == 3)
        #expect(abs(missingStacks.lineFactors[0] - (0.4 * 2.0 / 3.0)) < 1e-9)
        #expect(abs(missingStacks.lineFactors[1] - (0.6 * 2.0 / 3.0)) < 1e-9)
        #expect(abs(missingStacks.lineFactors[2] - (1.0 / 3.0)) < 1e-9)
        #expect(missingStacks.paneFactors == [m0Copy: 0.25, m1Copy: 0.75])

        let xCopy = try #require(copiedByOriginal[x.id]?.id)
        let yCopy = try #require(copiedByOriginal[y.id]?.id)
        let zCopy = try #require(copiedByOriginal[z.id]?.id)
        let mismatchedStacks = try #require(copiedByOriginal[mismatchedSplit.id]?.split?.stacks)
        #expect(mismatchedStacks == SplitStacks(
            lines: [[xCopy, yCopy], [zCopy]],
            lineFactors: [],
            paneFactors: [xCopy: 0.3, yCopy: 0.7]
        ))
    }

    /// A Tidy Tabs group's copy is a plain group of its name; a tab, a live folder and an unknown id give none.
    @Test func duplicateMakesAPlainGroupOfATidyTabsGroup() throws {
        var today = SidebarItem.container(.today(spaceID: space))
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        let read = SidebarItem.tab("https://read.example", parent: tidy.id)
        var live = SidebarItem.folder("Pull Requests", parent: today.id)
        live.liveFolder = LiveFolderData()
        tidy.children = [read.id]
        today.children = [tidy.id, live.id]
        let all = lookup([today, tidy, read, live])
        let copy = try #require(TabGroupEdits.duplicate(tidy.id, item: all, opener: nil, now: Date(timeIntervalSince1970: 0)))
        let group = try #require(copy.items.first { $0.id == copy.group })
        #expect(group.title == "Reading" && group.isFolder && !group.isTabGroup && group.children.count == 1)
        for id in [read.id, live.id, today.id, UUID()] {
            #expect(TabGroupEdits.duplicate(id, item: all, opener: nil, now: Date(timeIntervalSince1970: 0)) == nil)
        }
    }

    /// ⌥⌘T's group: the folder or group around the open tab, a pane's split's group, a Tidy Tabs or ⌘-click group, a
    /// group inside a group; none for a loose tab, a loose split's pane, a favorite or a tab in a live folder.
    @Test func newTabInGroupGoesToTheOpenTabsGroup() {
        var favorites = SidebarItem.container(.favorites(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        var today = SidebarItem.container(.today(spaceID: space))
        var work = SidebarItem.folder("Work", parent: pinned.id)
        var inner = SidebarItem.folder("Group 1", parent: work.id)
        var split = SidebarItem.split(parent: work.id), looseSplit = SidebarItem.split(parent: today.id)
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        let w = SidebarItem.tab("https://w.example", parent: work.id), i = SidebarItem.tab("https://i.example", parent: inner.id)
        let pane = SidebarItem.tab("https://pane.example", parent: split.id), loosePane = SidebarItem.tab("https://lp.example", parent: looseSplit.id)
        let read = SidebarItem.tab("https://read.example", parent: tidy.id), pr = SidebarItem.tab("https://github.com/a/b/pull/1", parent: live.id)
        let loose = SidebarItem.tab("https://loose.example", parent: today.id), favorite = SidebarItem.tab("https://f.example", parent: favorites.id)
        inner.children = [i.id]
        split.children = [pane.id]
        looseSplit.children = [loosePane.id]
        work.children = [w.id, inner.id, split.id]
        tidy.children = [read.id]
        live.children = [pr.id]
        favorites.children = [favorite.id]
        pinned.children = [work.id, live.id]
        today.children = [tidy.id, looseSplit.id, loose.id]
        let all = lookup([favorites, pinned, today, work, inner, split, looseSplit, tidy, live, w, i, pane, loosePane, read, pr, loose, favorite])
        #expect(TabGroupEdits.group(of: w.id, item: all) == work.id)
        #expect(TabGroupEdits.group(of: i.id, item: all) == inner.id)
        #expect(TabGroupEdits.group(of: pane.id, item: all) == work.id)
        #expect(TabGroupEdits.group(of: read.id, item: all) == tidy.id)
        for id in [loose.id, loosePane.id, favorite.id, pr.id, work.id, UUID()] {
            #expect(TabGroupEdits.group(of: id, item: all) == nil)
        }
    }

    /// New Tab in Group is offered with cards on or off, its key too, so ⌥⌘T opens a new tab in the open tab's folder, a
    /// pinned one included, without cards. It was a command of cards only, as New Group with Tab still is.
    @Test func newTabInGroupIsOfferedWithCardsOnOrOff() {
        #expect(TabGroupEdits.offers(action: "newTabInGroup", cards: true))
        #expect(TabGroupEdits.offers(action: "newTabInGroup", cards: false))
    }

    /// File ▸ Close Group closes the innermost group around the open tab, a split's group for a pane, a Tidy Tabs or ⌘-click
    /// group too, where the group's own menu says Close. None where it would delete what is pinned (a pinned group, one
    /// inside it, a live folder), none for a loose tab, and none with cards off.
    @Test func closeGroupClosesTheOpenTabsInnermostGroup() {
        var pinned = SidebarItem.container(.pinned(spaceID: space)), today = SidebarItem.container(.today(spaceID: space))
        var favorites = SidebarItem.container(.favorites(spaceID: space))
        var trip = SidebarItem.folder("Trip", parent: today.id), museums = SidebarItem.folder("Museums", parent: trip.id)
        var split = SidebarItem.split(parent: museums.id), looseSplit = SidebarItem.split(parent: today.id)
        var tidy = SidebarItem.tabGroup("Reading", parent: today.id)
        var work = SidebarItem.folder("Work", parent: pinned.id), inner = SidebarItem.folder("Inner", parent: work.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id), kept = SidebarItem.folder("Kept", parent: favorites.id)
        live.liveFolder = LiveFolderData()
        func tab(_ name: String, in parent: UUID) -> SidebarItem { .tab("https://\(name).example", parent: parent) }
        let hotel = tab("hotel", in: trip.id), pane = tab("pane", in: split.id), loosePane = tab("lp", in: looseSplit.id)
        let read = tab("read", in: tidy.id), loose = tab("loose", in: today.id), w = tab("w", in: work.id), i = tab("i", in: inner.id)
        let pr = tab("pr", in: live.id), pin = tab("pin", in: pinned.id), k = tab("k", in: kept.id)
        split.children = [pane.id]
        museums.children = [split.id]
        trip.children = [hotel.id, museums.id]
        looseSplit.children = [loosePane.id]
        tidy.children = [read.id]
        today.children = [tidy.id, trip.id, looseSplit.id, loose.id]
        inner.children = [i.id]
        work.children = [w.id, inner.id]
        live.children = [pr.id]
        pinned.children = [work.id, live.id, pin.id]
        kept.children = [k.id]
        favorites.children = [kept.id]
        let all = lookup([favorites, pinned, today, trip, museums, split, looseSplit, tidy, work, inner, live, kept,
                          hotel, pane, loosePane, read, loose, w, i, pr, pin, k])
        func closes(_ tab: SidebarItem, cards: Bool = true) -> UUID? { TabGroupEdits.groupToClose(with: tab.id, cards: cards, item: all) }
        #expect(closes(hotel) == trip.id)
        #expect(closes(pane) == museums.id, "the innermost group, and not Trip around it")
        #expect(closes(read) == tidy.id)
        for tab in [w, i, pr, pin, k] { #expect(closes(tab) == nil, "nothing above the line goes") }
        for tab in [loose, loosePane, trip] { #expect(closes(tab) == nil) }
        for tab in [hotel, pane, read, w] { #expect(closes(tab, cards: false) == nil) }
        #expect(TabGroupEdits.offers(action: "closeGroup", cards: true) && !TabGroupEdits.offers(action: "closeGroup", cards: false))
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

    /// A folder made on cards with no name given is called New Group, its name ready to type, and Arc's New Folder with
    /// cards off. The menu on picked tabs says New Group with N Tabs on cards (PickedTabsMenuTests).
    /// Arc's New Folder puts the folder at the end of Pinned, below the pinned tabs and folders already there, not first
    /// (Arc 1.177.0, Tabs ▸ New Folder…). An empty Pinned gets it as its one row.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1649"))
    func newFolderGoesLastInPinned() {
        #expect(TabGroupEdits.newFolderIndex(inPinnedOf: 0, atTop: false) == 0)
        #expect(TabGroupEdits.newFolderIndex(inPinnedOf: 1, atTop: false) == 1)
        #expect(TabGroupEdits.newFolderIndex(inPinnedOf: 21, atTop: false) == 21)
    }

    /// "New folders at the top" (Cra's own) puts it first instead, however many rows Pinned holds. The setting is off
    /// unless chosen, a settings.json from before it keeps Arc's way, and a choice made is kept.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1649"))
    func newFoldersAtTheTopIsOffUnlessChosen() throws {
        #expect(TabGroupEdits.newFolderIndex(inPinnedOf: 0, atTop: true) == 0)
        #expect(TabGroupEdits.newFolderIndex(inPinnedOf: 21, atTop: true) == 0)
        #expect(AppSettings().newFoldersAtTop == false, "Arc puts a new folder at the end of Pinned")
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.newFoldersAtTop == false, "a settings.json from before the setting keeps Arc's way")
        var on = AppSettings()
        on.newFoldersAtTop = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).newFoldersAtTop)
    }

    @Test func newGroupsAreCalledGroupOnCards() {
        #expect(TabGroupEdits.newName(cards: true) == "New Group")
        #expect(TabGroupEdits.newName(cards: false) == "New Folder")
    }

    /// New Group with Tab (shortcut or command bar) with rows picked in the sidebar groups every pick in sidebar order
    /// (a row inside a picked folder going with its folder), even when the open tab was unpicked; with nothing picked
    /// it falls back to the open tab alone (#2368). A pick whose folder closed since still counts after the listed
    /// picks unless a picked folder holds it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2368"))
    func newGroupWithTabGroupsEveryPickedRow() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let folder = UUID(), child = UUID(), closedFolder = UUID()
        let hiddenLo = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let hiddenHi = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let order = [folder, child, a, b, c, d]
        let chains: [UUID: [UUID]] = [child: [folder], hiddenLo: [closedFolder], hiddenHi: [closedFolder]]
        let folders: (UUID) -> [UUID] = { chains[$0] ?? [] }

        #expect(TabGroupEdits.targetsForNewGroup(picked: [], order: order, folders: folders, open: b) == [b],
                "nothing picked: the open tab alone")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [], order: order, folders: folders, open: nil) == [],
                "nothing picked and no open tab: nothing")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [c, a, b], order: order, folders: folders, open: a) == [a, b, c],
                "picked tabs follow sidebar order")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [c, b], order: order, folders: folders, open: a) == [b, c],
                "picks that leave the open tab out still group the picks, not the open tab")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [b], order: order, folders: folders, open: a) == [b],
                "a single picked tab groups that pick")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [folder, child, b], order: order, folders: folders, open: b) == [folder, b],
                "a row inside a picked folder goes with its folder")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [hiddenHi, hiddenLo, a], order: order, folders: folders, open: a) == [a, hiddenLo, hiddenHi],
                "picks in a closed folder still count in deterministic order after the listed picks")
        #expect(TabGroupEdits.targetsForNewGroup(picked: [closedFolder, hiddenLo], order: order, folders: folders, open: a) == [closedFolder],
                "a closed picked folder keeps its child with it")
    }
}
