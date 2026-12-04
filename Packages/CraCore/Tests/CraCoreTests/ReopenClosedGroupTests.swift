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
    /// they were, its tabs in order and which folders were open, above the line. One ⇧⌘T builds it all again in its place
    /// in Pinned, each tab back in its own folder or split. A folder that lost its tabs comes back empty, a split down to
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
}
