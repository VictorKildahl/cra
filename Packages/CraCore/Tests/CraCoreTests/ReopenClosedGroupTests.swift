import CraCore
import Foundation
import Testing

/// ⇧⌘T and ⌘Z after a group's header ✕ (Discussion #1104) or Delete Folder: the record the store keeps of the group
/// before its tabs go, and what one press builds again.
struct ReopenClosedGroupTests {
    let space = UUID()

    func tab(_ parent: UUID) -> SidebarItem { SidebarItem.tab("https://example.com/\(UUID().uuidString)", parent: parent) }

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    func anywhere(_: UUID) -> Bool { true }

    /// A ⌘-click group's ✕, as Dia's group header has it: the record keeps the group as it was, its name and the pinned
    /// tab its links came from, its links in order and whether it was open. One ⇧⌘T builds it again in its place with
    /// every link still in the Archive. Down to one link it does not come back and that link takes its place, as the group
    /// goes at one tab. With its space gone, at the top of the Today it goes back to; while it is back already, not at all.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1104"))
    func aCommandClickGroupComesBackInItsPlaceWithItsTabs() {
        var today = SidebarItem.container(.today(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        let source = tab(pinned.id)
        pinned.children = [source.id]
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        group.linkGroupSource = source.id
        let l1 = tab(group.id), l2 = tab(group.id), l3 = tab(group.id)
        group.children = [l1.id, l2.id, l3.id]
        let above = tab(today.id), below = tab(today.id)
        today.children = [above.id, group.id, below.id]
        let all = [today, pinned, source, group, l1, l2, l3, above, below]

        guard let closed = ReopenClosedGroup.closing(group.id, item: lookup(all), isOpen: { $0 == group.id }) else {
            Issue.record("the ✕ on Group 1 keeps no record")
            return
        }
        #expect(closed == ReopenClosedGroup.Record(frames: [group], archived: [l1.id, l2.id, l3.id], open: [group.id],
                                                   parent: today.id, index: 1, pinned: false),
                "Group 1 as it was, with its source, its links in order, open, second in Today")

        // The ✕: the links go to the Archive, and the group with them.
        today.children = [above.id, below.id]
        let after = lookup([today, pinned, source, above, below])
        func reopen(item: ((UUID) -> SidebarItem?)? = nil, today home: UUID? = nil,
                    inArchive: (UUID) -> Bool) -> ReopenClosedGroup.Reopened? {
            ReopenClosedGroup.reopened(closed, today: home ?? today.id, pinned: pinned.id, item: item ?? after, inSpace: anywhere,
                                       inArchive: inArchive)
        }
        #expect(reopen(inArchive: { closed.archived.contains($0) })
                == ReopenClosedGroup.Reopened(frames: [group], rows: [l1.id: group.id, l2.id: group.id, l3.id: group.id],
                                              top: [group.id], parent: today.id, index: 1),
                "one ⇧⌘T: Group 1 between above and below, as it was, its three links in it")

        let partial = reopen(inArchive: { $0 != l2.id })
        #expect(partial?.frames.first?.children == [l1.id, l3.id] && partial?.rows[l2.id] == nil,
                "the Library took l2 back meanwhile: Group 1 with l1 and l3, l2 left where it is")
        #expect(reopen(inArchive: { $0 == l3.id })
                == ReopenClosedGroup.Reopened(frames: [], rows: [l3.id: today.id], top: [l3.id], parent: today.id, index: 1),
                "down to one link the group stays gone, and l3 comes back in its place")

        var shorter = today
        shorter.children = []
        #expect(reopen(item: lookup([shorter]), inArchive: { _ in true })?.index == 0, "at the place a shorter Today still has")
        let elsewhere = SidebarItem.container(.today(spaceID: UUID()))
        #expect(reopen(item: lookup([elsewhere]), today: elsewhere.id, inArchive: { _ in true })?.parent == elsewhere.id,
                "its space gone: at the top of the Today it goes back to")
        #expect(reopen(item: lookup([today, group]), inArchive: { _ in true }) == nil,
                "Group 1 is back already: the tab goes back alone")
    }

    /// A Tidy Tabs group's ✕ (Arc's "Close tab group"): it comes back as one, still a Tidy Tabs group, closed as it was on
    /// cards, in its place in Today. With one tab left in the Archive it still comes back, as a Tidy Tabs group of one
    /// stays.
    @Test(.bug("https://github.com/VictorKildahl/cra/discussions/1104"))
    func aTidyTabsGroupComesBackAsOne() {
        var today = SidebarItem.container(.today(spaceID: space))
        let pinned = SidebarItem.container(.pinned(spaceID: space))
        var reading = SidebarItem.tabGroup("Reading", parent: today.id)
        let r1 = tab(reading.id), r2 = tab(reading.id), loose = tab(today.id)
        reading.children = [r1.id, r2.id]
        today.children = [reading.id, loose.id]

        guard let closed = ReopenClosedGroup.closing(reading.id, item: lookup([today, pinned, reading, r1, r2, loose]),
                                                     isOpen: { _ in false }) else {
            Issue.record("the ✕ on Reading keeps no record")
            return
        }
        #expect(closed == ReopenClosedGroup.Record(frames: [reading], archived: [r1.id, r2.id], open: [], parent: today.id,
                                                   index: 0, pinned: false),
                "Reading as it was, its tabs in order, closed, first in Today")

        today.children = [loose.id]
        let back = ReopenClosedGroup.reopened(closed, today: today.id, pinned: pinned.id, item: lookup([today, pinned, loose]),
                                              inSpace: anywhere, inArchive: { _ in true })
        #expect(back == ReopenClosedGroup.Reopened(frames: [reading], rows: [r1.id: reading.id, r2.id: reading.id],
                                                   top: [reading.id], parent: today.id, index: 0)
                && back?.frames.first?.isTabGroup == true,
                "one ⇧⌘T: Reading, still a Tidy Tabs group, at the top of Today with both tabs")
        let one = ReopenClosedGroup.reopened(closed, today: today.id, pinned: pinned.id, item: lookup([today, pinned, loose]),
                                             inSpace: anywhere, inArchive: { $0 == r2.id })
        #expect(one?.frames.first?.children == [r2.id] && one?.top == [reading.id], "the Library took r1: Reading with r2")
    }

    /// Delete Folder (archives tabs) on a pinned folder: the record keeps the folder and every folder and split in it as
    /// they were, its tabs in order and which folders were open, above the line. `reopened`, which ⌘Z uses after Delete
    /// Folder, builds it all again in its place in Pinned, each tab back in its own folder or split. A folder that lost its tabs comes back empty, a split down to
    /// one pane does not and that pane takes its place, and a split that lost its focused pane focuses its first. A folder
    /// inside comes back in its parent, or at the top of Pinned, not of Today, once that parent is gone or in another
    /// space. No record for a folder with no tab, a live folder, a folder in Favorites or a tab.
    @Test func deleteFolderComesBackInPinnedWithItsTabs() {
        let today = SidebarItem.container(.today(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space)), favorites = SidebarItem.container(.favorites(spaceID: space))
        var project = SidebarItem.folder("Project", parent: pinned.id)
        project.folderSymbol = .airplane
        project.folderIcon = .white
        var docs = SidebarItem.folder("Docs", parent: project.id)
        docs.folderSystemSymbol = "doc.text"
        let later = SidebarItem.folder("Later", parent: project.id)
        var split = SidebarItem.split(parent: project.id)
        let p1 = tab(project.id), p2 = tab(docs.id), p3 = tab(project.id)
        let s1 = tab(split.id), s2 = tab(split.id), s3 = tab(split.id)
        var s = SplitData()
        s.widthFactors = [s1.id: 0.3, s2.id: 0.3, s3.id: 0.4]
        s.focusTabID = s2.id
        split.data = .split(s)
        split.children = [s1.id, s2.id, s3.id]
        docs.children = [p2.id]
        project.children = [p1.id, docs.id, split.id, p3.id, later.id]
        let first = tab(pinned.id), last = tab(pinned.id)
        let bare = SidebarItem.folder("Bare", parent: pinned.id)
        var live = SidebarItem.folder("Pull Requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        pinned.children = [first.id, project.id, last.id, bare.id, live.id]
        var fav = SidebarItem.folder("Fav", parent: favorites.id)
        let f1 = tab(fav.id)
        fav.children = [f1.id]
        favorites.children = [fav.id]
        let all = [today, pinned, favorites, project, docs, later, split, p1, p2, p3, s1, s2, s3, first, last, bare, live, fav, f1]

        guard let closed = ReopenClosedGroup.closing(project.id, item: lookup(all), isOpen: { $0 == project.id || $0 == split.id })
        else {
            Issue.record("Delete Folder on Project keeps no record")
            return
        }
        #expect(closed == ReopenClosedGroup.Record(frames: [project, docs, split, later], archived: [p1.id, p2.id, s1.id, s2.id, s3.id, p3.id],
                                                   open: [project.id], parent: pinned.id, index: 1, pinned: true),
                "every folder and split in Project as it was, its tabs in order, Project open, Docs and Later closed, in Pinned")
        for (id, what) in [(bare.id, "a folder with no tab"), (live.id, "a live folder"), (fav.id, "a folder in Favorites"),
                           (p1.id, "a tab")] {
            #expect(ReopenClosedGroup.closing(id, item: lookup(all), isOpen: { _ in true }) == nil, "\(what) keeps none")
        }

        // Delete Folder: Project and what it holds leave Pinned, its tabs go to the Archive.
        pinned.children = [first.id, last.id, bare.id, live.id]
        let after = lookup([today, pinned, first, last, bare, live])
        #expect(ReopenClosedGroup.reopened(closed, today: today.id, pinned: pinned.id, item: after, inSpace: anywhere,
                                           inArchive: { closed.archived.contains($0) })
                == ReopenClosedGroup.Reopened(frames: [project, later, split, docs],
                                              rows: [p1.id: project.id, p2.id: docs.id, s1.id: split.id, s2.id: split.id,
                                                     s3.id: split.id, p3.id: project.id],
                                              top: [project.id], parent: pinned.id, index: 1),
                "one ⇧⌘T: Project in Pinned between first and last, as it was, with Docs, the split and Later, each tab in its own")

        let partial = ReopenClosedGroup.reopened(closed, today: today.id, pinned: pinned.id, item: after, inSpace: anywhere,
                                                 inArchive: { $0 != p2.id && $0 != s2.id })
        var focused = s
        focused.widthFactors = [s1.id: 0.3, s3.id: 0.4]
        focused.focusTabID = s1.id
        #expect(partial?.frames.first?.children == [p1.id, docs.id, split.id, p3.id, later.id]
                && partial?.frames.first { $0.id == docs.id }?.children == []
                && partial?.frames.first { $0.id == split.id }?.split == focused,
                "the Library took p2 and s2: Docs back empty, the split with s1 and s3, focused on s1")
        let one = ReopenClosedGroup.reopened(closed, today: today.id, pinned: pinned.id, item: after, inSpace: anywhere,
                                             inArchive: { $0 != s2.id && $0 != s3.id })
        #expect(one?.frames.first?.children == [p1.id, docs.id, s1.id, p3.id, later.id] && one?.rows[s1.id] == project.id
                && one?.frames.contains { $0.id == split.id } == false,
                "the Library took s2 and s3: the split stays gone, and s1 takes its place in Project")

        // Delete Folder on Docs, inside Project: back in Project at its place; with Project gone or in another space, at
        // the top of Pinned.
        guard let inner = ReopenClosedGroup.closing(docs.id, item: lookup(all), isOpen: { _ in false }) else {
            Issue.record("Delete Folder on Docs, a folder inside a pinned folder, keeps no record")
            return
        }
        #expect(inner.pinned && inner.parent == project.id && inner.index == 1, "Docs above the line too, second in Project")
        project.children = [p1.id, split.id, p3.id, later.id]
        pinned.children = [first.id, project.id, last.id]
        #expect(ReopenClosedGroup.reopened(inner, today: today.id, pinned: pinned.id, item: lookup([today, pinned, project]),
                                           inSpace: anywhere, inArchive: { $0 == p2.id })
                == ReopenClosedGroup.Reopened(frames: [docs], rows: [p2.id: docs.id], top: [docs.id], parent: project.id, index: 1),
                "Docs back in Project, second, with p2")
        var topDocs = docs
        topDocs.parentID = pinned.id
        #expect(ReopenClosedGroup.reopened(inner, today: today.id, pinned: pinned.id, item: lookup([today, pinned]),
                                           inSpace: anywhere, inArchive: { $0 == p2.id })
                == ReopenClosedGroup.Reopened(frames: [topDocs], rows: [p2.id: docs.id], top: [docs.id], parent: pinned.id, index: 0),
                "Project gone: Docs at the top of Pinned, not of Today")
        #expect(ReopenClosedGroup.reopened(inner, today: today.id, pinned: pinned.id, item: lookup([today, pinned, project]),
                                           inSpace: { $0 != project.id }, inArchive: { $0 == p2.id })?.parent == pinned.id,
                "Project in another space: the top of Pinned")
    }

    /// Delete Folder on a pinned folder with two tabs, as Victor measured Arc 1.176.1 (review of #1207). The first ⇧⌘T
    /// brings back the folder alone, empty, in its place in Pinned, and takes no tab out of the Archive. The next ⇧⌘T puts
    /// the tab archived last back into it, and the one after puts the other back before it, as it was. ⌘Z brings back the
    /// folder with both tabs at once. The record stays until its last tab is back.
    @Test func deleteFolderBringsBackTheFolderFirstThenOneTabAPress() {
        let today = SidebarItem.container(.today(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var launch = SidebarItem.folder("Launch", parent: pinned.id)
        let k1 = tab(launch.id), k2 = tab(launch.id), first = tab(pinned.id)
        launch.children = [k1.id, k2.id]
        pinned.children = [first.id, launch.id]
        guard let closed = ReopenClosedGroup.closing(launch.id, deleting: true, item: lookup([today, pinned, launch, k1, k2, first]),
                                                     isOpen: { _ in true }), closed.foldersFirst else {
            Issue.record("Delete Folder on Launch keeps no record that brings the folder back first")
            return
        }
        var records = ReopenClosedGroup.Records()
        records.keep(closed)
        // Delete Folder: Launch leaves Pinned, and k1 then k2 go to the Archive, so ⇧⌘T takes k2 first.
        pinned.children = [first.id]
        var archive: Set<UUID> = [k1.id, k2.id]
        func press(_ tab: UUID, undo: Bool = false, _ sidebar: [SidebarItem]) -> ReopenClosedGroup.Reopened? {
            records.reopening(tab, inPlace: true, undo: undo, today: today.id, pinned: pinned.id, item: lookup(sidebar),
                              inSpace: anywhere, inArchive: { archive.contains($0) })?.back
        }

        var empty = launch
        empty.children = []
        #expect(press(k2.id, [today, pinned, first])
                == ReopenClosedGroup.Reopened(frames: [empty], rows: [:], top: [launch.id], parent: pinned.id, index: 1),
                "the first ⇧⌘T: Launch alone, empty, in its place in Pinned, and k2 stays in the Archive")
        #expect(records.all == [closed], "the record stays for the next press")

        pinned.children = [first.id, launch.id]
        #expect(press(k2.id, [today, pinned, first, empty])
                == ReopenClosedGroup.Reopened(frames: [], rows: [k2.id: launch.id], top: [k2.id], parent: launch.id, index: 0),
                "the next ⇧⌘T: k2 back into Launch")
        #expect(records.all == [closed], "k1 is still in the Archive: the record stays")
        archive.remove(k2.id)
        var withK2 = launch
        withK2.children = [k2.id]
        #expect(press(k1.id, [today, pinned, first, withK2, k2])
                == ReopenClosedGroup.Reopened(frames: [], rows: [k1.id: launch.id], top: [k1.id], parent: launch.id, index: 0),
                "the ⇧⌘T after it: k1 back into Launch, before k2, as it was")
        #expect(records.all.isEmpty, "both tabs are back: the record ends")

        // Delete Folder again, then ⌘Z.
        records.keep(closed)
        archive = [k1.id, k2.id]
        pinned.children = [first.id]
        #expect(press(k2.id, undo: true, [today, pinned, first])
                == ReopenClosedGroup.Reopened(frames: [launch], rows: [k1.id: launch.id, k2.id: launch.id], top: [launch.id],
                                              parent: pinned.id, index: 1),
                "⌘Z: Launch back with k1 and k2 at once, in its place")
        #expect(records.all.isEmpty, "and its record ends")
    }

    /// Delete Folder on a pinned folder that holds a folder and a split: the first ⇧⌘T brings back Project with Docs and
    /// Later in it, empty. A split stands only with two panes, so it comes back on the press that reaches one of its panes,
    /// with every pane still in the Archive, as the one row the sidebar shows; with one pane left, as that tab in its
    /// place. Each row goes back after the nearest row before it that is back, so the last press leaves Project as it was.
    @Test func deleteFolderBringsBackNestedFoldersFirstAndASplitAsOneRow() {
        let today = SidebarItem.container(.today(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var project = SidebarItem.folder("Project", parent: pinned.id)
        var docs = SidebarItem.folder("Docs", parent: project.id)
        var later = SidebarItem.folder("Later", parent: project.id)
        var split = SidebarItem.split(parent: project.id)
        let p1 = tab(project.id), p2 = tab(docs.id), p3 = tab(project.id), s1 = tab(split.id), s2 = tab(split.id)
        var s = SplitData()
        s.focusTabID = s2.id
        split.data = .split(s)
        split.children = [s1.id, s2.id]
        docs.children = [p2.id]
        project.children = [p1.id, docs.id, split.id, p3.id, later.id]
        pinned.children = [project.id]
        let all = [today, pinned, project, docs, later, split, p1, p2, p3, s1, s2]
        guard let closed = ReopenClosedGroup.closing(project.id, deleting: true, item: lookup(all), isOpen: { _ in false }) else {
            Issue.record("Delete Folder on Project keeps no record")
            return
        }
        // Delete Folder archives p1, p2, s1, s2 and p3 in that order: ⇧⌘T takes p3, then s2, s1, p2 and p1.
        pinned.children = []
        var archive = Set(closed.archived)
        func next(_ tab: UUID, _ sidebar: [SidebarItem]) -> ReopenClosedGroup.Reopened? {
            ReopenClosedGroup.next(closed, tab: tab, undo: false, today: today.id, pinned: pinned.id, item: lookup(sidebar),
                                   inSpace: anywhere, inArchive: { archive.contains($0) })
        }

        project.children = [docs.id, later.id]
        docs.children = []
        later.children = []
        #expect(next(p3.id, [today, pinned])
                == ReopenClosedGroup.Reopened(frames: [project, later, docs], rows: [:], top: [project.id], parent: pinned.id, index: 0),
                "the first ⇧⌘T: Project with Docs and Later, empty, no split, no tab")

        pinned.children = [project.id]
        #expect(next(p3.id, [today, pinned, project, docs, later])
                == ReopenClosedGroup.Reopened(frames: [], rows: [p3.id: project.id], top: [p3.id], parent: project.id, index: 1),
                "p3 back after Docs, the nearest row before it that is back")
        archive.remove(p3.id)
        project.children = [docs.id, p3.id, later.id]
        #expect(next(s2.id, [today, pinned, project, docs, later, p3])
                == ReopenClosedGroup.Reopened(frames: [split], rows: [s1.id: split.id, s2.id: split.id], top: [split.id],
                                              parent: project.id, index: 1),
                "s2's press: the split with s1 and s2, as one row, between Docs and p3")
        #expect(ReopenClosedGroup.next(closed, tab: s2.id, undo: false, today: today.id, pinned: pinned.id,
                                       item: lookup([today, pinned, project, docs, later, p3]), inSpace: anywhere,
                                       inArchive: { $0 == s2.id })
                == ReopenClosedGroup.Reopened(frames: [], rows: [s2.id: project.id], top: [s2.id], parent: project.id, index: 1),
                "with s1 out of the Archive already, s2 alone in the split's place")
        archive.subtract([s1.id, s2.id])
        project.children = [docs.id, split.id, p3.id, later.id]
        #expect(next(p2.id, [today, pinned, project, docs, later, p3, split, s1, s2])
                == ReopenClosedGroup.Reopened(frames: [], rows: [p2.id: docs.id], top: [p2.id], parent: docs.id, index: 0),
                "p2 back into Docs")
        archive.remove(p2.id)
        docs.children = [p2.id]
        #expect(next(p1.id, [today, pinned, project, docs, later, p3, split, s1, s2, p2])
                == ReopenClosedGroup.Reopened(frames: [], rows: [p1.id: project.id], top: [p1.id], parent: project.id, index: 0),
                "p1 back first in Project: Project holds p1, Docs, the split, p3 and Later again, as it did")
        #expect(next(p1.id, [today, pinned, docs, later]) == nil, "Project deleted again meanwhile: p1 goes back alone")
    }

    /// A ⌘-click group dragged into a folder, then Delete Folder on that folder (Greptile on #1207): the first ⇧⌘T brings
    /// back the folder without the group, which cannot stand empty, and the next press brings the group back into the
    /// folder as one row with its links, not its links loose in Pinned.
    @Test func deleteFolderBringsBackANestedCommandClickGroupAsOneRow() {
        let today = SidebarItem.container(.today(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var project = SidebarItem.folder("Project", parent: pinned.id)
        var group = SidebarItem.folder("Group 1", parent: project.id)
        group.linkGroup = true
        let p1 = tab(project.id), l1 = tab(group.id), l2 = tab(group.id)
        group.children = [l1.id, l2.id]
        project.children = [p1.id, group.id]
        pinned.children = [project.id]
        let all = [today, pinned, project, group, p1, l1, l2]
        guard let closed = ReopenClosedGroup.closing(project.id, deleting: true, item: lookup(all), isOpen: { $0 == group.id }) else {
            Issue.record("Delete Folder on Project keeps no record")
            return
        }
        // Delete Folder archives p1, l1 and l2 in that order: ⇧⌘T takes l2, then l1, then p1.
        pinned.children = []
        var archive = Set(closed.archived)
        func next(_ tab: UUID, _ sidebar: [SidebarItem]) -> ReopenClosedGroup.Reopened? {
            ReopenClosedGroup.next(closed, tab: tab, undo: false, today: today.id, pinned: pinned.id, item: lookup(sidebar),
                                   inSpace: anywhere, inArchive: { archive.contains($0) })
        }
        project.children = []
        #expect(next(l2.id, [today, pinned])
                == ReopenClosedGroup.Reopened(frames: [project], rows: [:], top: [project.id], parent: pinned.id, index: 0),
                "the first ⇧⌘T: Project alone, empty")
        pinned.children = [project.id]
        #expect(next(l2.id, [today, pinned, project])
                == ReopenClosedGroup.Reopened(frames: [group], rows: [l1.id: group.id, l2.id: group.id], top: [group.id],
                                              parent: project.id, index: 0),
                "l2's press: Group 1 with l1 and l2, as one row, back in Project")
        archive.subtract([l1.id, l2.id])
        project.children = [group.id]
        #expect(next(p1.id, [today, pinned, project, group, l1, l2])
                == ReopenClosedGroup.Reopened(frames: [], rows: [p1.id: project.id], top: [p1.id], parent: project.id, index: 0),
                "p1 back first in Project, before Group 1, as it was")
    }

    /// The ✕ stays as it was: one ⇧⌘T brings back a Tidy Tabs group or a ⌘-click group with all its tabs. Delete Folder on
    /// either does the same, since neither stands empty.
    @Test func aGroupThatCannotStandEmptyComesBackWholeOnOnePress() {
        var today = SidebarItem.container(.today(spaceID: space))
        let pinned = SidebarItem.container(.pinned(spaceID: space))
        var reading = SidebarItem.tabGroup("Reading", parent: today.id)
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        let r1 = tab(reading.id), r2 = tab(reading.id), l1 = tab(group.id), l2 = tab(group.id)
        reading.children = [r1.id, r2.id]
        group.children = [l1.id, l2.id]
        today.children = [reading.id, group.id]
        let before = lookup([today, pinned, reading, group, r1, r2, l1, l2])
        var gone = today
        gone.children = []
        for (g, tabs) in [(reading, [r1.id, r2.id]), (group, [l1.id, l2.id])] {
            for deleting in [false, true] {
                guard let closed = ReopenClosedGroup.closing(g.id, deleting: deleting, item: before, isOpen: { _ in true }) else {
                    Issue.record("\(g.displayTitle) keeps no record")
                    continue
                }
                #expect(!closed.foldersFirst)
                #expect(ReopenClosedGroup.next(closed, tab: tabs[1], undo: false, today: today.id, pinned: pinned.id,
                                               item: lookup([gone, pinned]), inSpace: anywhere, inArchive: { _ in true })?.rows
                        == [tabs[0]: g.id, tabs[1]: g.id],
                        "\(deleting ? "Delete Folder" : "the ✕") on \(g.displayTitle), then one ⇧⌘T: the group with both tabs")
            }
        }
    }

    /// A header's ✕ that a page's "Leave site?" Cancel stopped (Greptile on #1207): Reading keeps r2, so its record goes.
    /// When r2 closes later and Reading goes with it, ⇧⌘T brings back r2 alone, not Reading with r1 and r2. A Delete
    /// Folder record stays when a tab that is back from it is kept open later: Delete Folder asks no page.
    @Test func aCanceledCloseKeepsNoRecord() {
        var today = SidebarItem.container(.today(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var reading = SidebarItem.tabGroup("Reading", parent: today.id)
        let r1 = tab(reading.id), r2 = tab(reading.id)
        reading.children = [r1.id, r2.id]
        today.children = [reading.id]
        var launch = SidebarItem.folder("Launch", parent: pinned.id)
        let k1 = tab(launch.id)
        launch.children = [k1.id]
        pinned.children = [launch.id]
        let all = lookup([today, pinned, reading, r1, r2, launch, k1])
        guard let closeReading = ReopenClosedGroup.closing(reading.id, item: all, isOpen: { _ in true }),
              let deleteLaunch = ReopenClosedGroup.closing(launch.id, deleting: true, item: all, isOpen: { _ in true }) else {
            Issue.record("set up: no record for Reading or Launch")
            return
        }
        var records = ReopenClosedGroup.Records()
        records.keep(deleteLaunch)
        records.keep(closeReading)

        // The ✕ on Reading: r1 closes, r2's page asks, and Cancel keeps r2 in Reading.
        records.canceled(r2.id)
        #expect(records.all == [deleteLaunch], "the ✕'s record goes; Delete Folder's stays")
        // r2 closed later, and Reading with it.
        today.children = []
        #expect(records.reopening(r2.id, inPlace: true, undo: false, today: today.id, pinned: pinned.id, item: lookup([today, pinned]),
                                  inSpace: anywhere, inArchive: { $0 == r1.id || $0 == r2.id }) == nil,
                "⇧⌘T: r2 back alone, not Reading with r1 and r2")
        records.canceled(k1.id)
        #expect(records.all == [deleteLaunch], "a tab back from Delete Folder kept open later leaves its record")
    }

    /// A ⌘-click group of two goes at one tab when one of them closes (its row's ✕, ⌘W, its menu), and the other is left
    /// loose in its place (`LinkGroupFolder.dissolves`). The record keeps the group as it was, the tab that closed and the
    /// one left. One ⇧⌘T or ⌘Z builds the group again in its place with both, in their order. With the loose tab moved
    /// meanwhile, the group stays gone and the closed tab comes back alone in its place. None while the group keeps two
    /// tabs, for a tab in no ⌘-click group, and none while the header's ✕ closes the group's tabs one at a time: the ✕'s
    /// own record brings all of them back.
    @Test func aCommandClickGroupThatWentWithItsTabComesBackWithBoth() {
        var today = SidebarItem.container(.today(spaceID: space)), pinned = SidebarItem.container(.pinned(spaceID: space))
        let source = tab(pinned.id)
        pinned.children = [source.id]
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        group.linkGroupSource = source.id
        let l1 = tab(group.id), l2 = tab(group.id)
        group.children = [l1.id, l2.id]
        var three = SidebarItem.folder("Group 2", parent: today.id)
        three.linkGroup = true
        let m1 = tab(three.id), m2 = tab(three.id), m3 = tab(three.id)
        three.children = [m1.id, m2.id, m3.id]
        var trip = SidebarItem.folder("Trip", parent: today.id)
        let t1 = tab(trip.id), t2 = tab(trip.id)
        trip.children = [t1.id, t2.id]
        let above = tab(today.id), below = tab(today.id)
        today.children = [above.id, group.id, below.id, three.id, trip.id]
        let before = lookup([today, pinned, source, group, l1, l2, three, m1, m2, m3, trip, t1, t2, above, below])

        let going = ReopenClosedGroup.Record(frames: [group], archived: [l2.id], kept: [l1.id], open: [group.id],
                                             parent: today.id, index: 1, pinned: false)
        #expect(ReopenClosedGroup.goingWith(l2.id, item: before, isOpen: { $0 == group.id }) == going,
                "l2 closes: Group 1 as it was, open, second in Today, l2 to the Archive and l1 left loose in its place")
        let goingFirst = ReopenClosedGroup.Record(frames: [group], archived: [l1.id], kept: [l2.id], open: [],
                                                  parent: today.id, index: 1, pinned: false)
        #expect(ReopenClosedGroup.goingWith(l1.id, item: before, isOpen: { _ in false }) == goingFirst,
                "l1 closes: l2 left loose, Group 1 closed as it was")
        for (id, what) in [(m2.id, "a tab of a ⌘-click group that keeps two"), (t2.id, "a tab in a folder"),
                           (below.id, "a loose tab"), (group.id, "the group itself")] {
            #expect(ReopenClosedGroup.goingWith(id, item: before, isOpen: { _ in true }) == nil, "\(what) keeps none")
        }

        // l2 closes, and Group 1 goes at one tab: l1 takes its place.
        var loose = l1
        loose.parentID = today.id
        today.children = [above.id, l1.id, below.id, three.id, trip.id]
        let after = lookup([today, pinned, source, loose, three, m1, m2, m3, trip, t1, t2, above, below])
        #expect(ReopenClosedGroup.reopened(going, today: today.id, pinned: pinned.id, item: after, inSpace: anywhere,
                                           inArchive: { $0 == l2.id })
                == ReopenClosedGroup.Reopened(frames: [group], rows: [l1.id: group.id, l2.id: group.id], top: [group.id],
                                              parent: today.id, index: 1),
                "one ⇧⌘T: Group 1 back between above and below, open, with l1 and l2 in their order")

        var moved = loose, tripWithL1 = trip, shorter = today
        moved.parentID = trip.id
        tripWithL1.children = [t1.id, t2.id, l1.id]
        shorter.children = [above.id, below.id, three.id, trip.id]
        let elsewhere = lookup([shorter, pinned, moved, tripWithL1])
        #expect(ReopenClosedGroup.reopened(going, today: today.id, pinned: pinned.id, item: elsewhere, inSpace: anywhere,
                                           inArchive: { $0 == l2.id })
                == ReopenClosedGroup.Reopened(frames: [], rows: [l2.id: today.id], top: [l2.id], parent: today.id, index: 1),
                "l1 dragged into Trip meanwhile: Group 1 stays gone, and l2 comes back alone in its place")

        var records = ReopenClosedGroup.Records()
        records.keep(going)
        let undone = records.reopening(l2.id, inPlace: true, undo: true, today: today.id, pinned: pinned.id, item: after,
                                       inSpace: anywhere, inArchive: { $0 == l2.id })
        #expect(undone?.back.top == [group.id] && records.all.isEmpty,
                "⌘Z: Group 1 back with l1 and l2 in one press, and the record ends")

        // The header's ✕ on Group 1 keeps its record, then closes l1 first: Group 1 goes at one tab, l2 left. The ✕'s
        // record brings both back, so none is kept for l1 alone.
        guard let close = ReopenClosedGroup.closing(group.id, item: before, isOpen: { _ in true }) else {
            Issue.record("set up: the ✕ on Group 1 keeps no record")
            return
        }
        records.keep(close)
        records.keep(goingFirst)
        #expect(records.all == [close], "the ✕'s record stays the only one")
    }
}
