import CraCore
import Foundation
import Testing

/// Two Macs' sidebars put together for sync: what changed on either since the bundle both were
/// written from is kept, and an item gone on either stays gone.
struct SidebarMergeTests {
    /// A space with a folder in Pinned that holds two tabs, and one tab in Today.
    struct Fixture {
        var doc = SidebarDocument.fresh()
        let folder: SidebarItem
        let first: SidebarItem
        let second: SidebarItem
        let today: SidebarItem

        init() {
            let space = doc.spaces[0]
            var folder = SidebarItem.folder("Work", parent: space.pinnedContainerID)
            let first = SidebarItem.tab("https://example.com/first", title: "First", parent: folder.id)
            let second = SidebarItem.tab("https://example.com/second", title: "Second", parent: folder.id)
            let today = SidebarItem.tab("https://example.com/today", title: "Today", parent: space.todayContainerID)
            folder.children = [first.id, second.id]
            doc.items += [folder, first, second, today]
            doc.items = doc.items.map { it in
                var it = it
                if it.id == space.pinnedContainerID { it.children = [folder.id] }
                if it.id == space.todayContainerID { it.children = [today.id] }
                return it
            }
            self.folder = folder
            self.first = first
            self.second = second
            self.today = today
        }
    }

    func ids(_ doc: SidebarDocument) -> Set<UUID> { Set(doc.items.map(\.id)) }
    func item(_ id: UUID, in doc: SidebarDocument) -> SidebarItem? { doc.items.first { $0.id == id } }
    func without(_ id: UUID, _ doc: SidebarDocument) -> SidebarDocument {
        var d = doc
        d.items = d.items.filter { $0.id != id }.map { it in
            var it = it
            it.children.removeAll { $0 == id }
            return it
        }
        return d
    }
    func retitled(_ id: UUID, _ title: String, _ doc: SidebarDocument) -> SidebarDocument {
        var d = doc
        d.items = d.items.map { it in
            guard it.id == id, var tab = it.tab else { return it }
            tab.savedTitle = title
            var it = it
            it.data = .tab(tab)
            return it
        }
        return d
    }
    func added(_ tab: SidebarItem, under parentID: UUID, _ doc: SidebarDocument) -> SidebarDocument {
        var d = doc
        d.items.append(tab)
        d.items = d.items.map { it in
            guard it.id == parentID else { return it }
            var it = it
            it.children.append(tab.id)
            return it
        }
        return d
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1359"))
    func aProfileMadeHereStaysWhenTheOtherMacMadeOne() {
        var base = Fixture().doc
        base.profiles = []
        let work = BrowserProfile(id: UUID(), name: "Work")
        let home = BrowserProfile(id: UUID(), name: "Home")
        var local = base, remote = base
        local.profiles = [work]
        local.spaces[0].profileID = work.id
        remote.profiles = [home]
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        #expect(merged.profiles?.map(\.name) == ["Home", "Work"])
        #expect(merged.spaces[0].profileID == work.id)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1359"))
    func aLinkGroupRenamedHereStaysAPlainFolder() {
        let f = Fixture()
        var base = f.doc
        base.items = base.items.map { it in
            var it = it
            if it.id == f.folder.id {
                it.title = nil
                it.linkGroup = true
                it.linkGroupSource = UUID()
            }
            return it
        }
        var local = base
        local.items = local.items.map { it in
            var it = it
            if it.id == f.folder.id {
                it.title = "My videos"
                it.linkGroup = nil
                it.linkGroupSource = nil
            }
            return it
        }
        let tab = SidebarItem.tab("https://example.com/new", title: "New", parent: f.folder.id)
        let remote = added(tab, under: f.folder.id, base)
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        let folder = item(f.folder.id, in: merged)
        #expect(folder?.title == "My videos")
        #expect(folder?.linkGroup == nil)
        #expect(folder?.linkGroupSource == nil)
        #expect(folder?.isLinkGroup == false)
        #expect(folder?.children.contains(tab.id) == true)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1359"))
    func theDefaultProfileRenamedHereKeepsItsName() {
        let f = Fixture()
        var local = f.doc
        local.defaultProfileName = "Work"
        let today = f.doc.spaces[0].todayContainerID
        let tab = SidebarItem.tab("https://example.com/new", title: "New", parent: today)
        let remote = added(tab, under: today, f.doc)
        #expect(SidebarMerge.merge(base: f.doc, local: local, remote: remote).defaultProfileName == "Work")
    }

    @Test func profileMergeKeepsRemoteConflictsAndDeletions() {
        let f = Fixture()
        var local = f.doc, remote = f.doc
        local.defaultProfileName = "Mine"
        remote.defaultProfileName = "Theirs"
        #expect(SidebarMerge.merge(base: f.doc, local: local, remote: remote).defaultProfileName == "Theirs")

        var base = f.doc
        let work = BrowserProfile(id: UUID(), name: "Work")
        base.profiles = [work]
        local = base
        remote = retitled(f.today.id, "Renamed", base)
        remote.profiles = []
        #expect(SidebarMerge.merge(base: base, local: local, remote: remote).profiles == [])

        local.defaultProfileName = "Mine"
        remote.defaultProfileName = nil
        #expect(SidebarMerge.mergeWithoutBase(local: local, remote: remote).defaultProfileName == nil)
    }

    /// The bug: a tab closed here, and the other Mac wrote from the bundle before the close.
    @Test func aTabClosedHereStaysClosed() {
        let f = Fixture()
        let local = without(f.second.id, f.doc)
        let remote = retitled(f.today.id, "Today, renamed", f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.second.id, in: merged) == nil)
        #expect(item(f.folder.id, in: merged)?.children == [f.first.id])
        #expect(item(f.today.id, in: merged)?.tab?.savedTitle == "Today, renamed")
    }

    @Test func aTabClosedThereGoesHereToo() {
        let f = Fixture()
        let local = retitled(f.first.id, "First, renamed", f.doc)
        let remote = without(f.first.id, f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.first.id, in: merged) == nil)
        #expect(item(f.folder.id, in: merged)?.children == [f.second.id])
    }

    @Test func tabsOpenedOnBothMacsAreOnBoth() {
        let f = Fixture()
        let here = SidebarItem.tab("https://example.com/here", title: "Here", parent: f.doc.spaces[0].todayContainerID)
        let there = SidebarItem.tab("https://example.com/there", title: "There", parent: f.doc.spaces[0].todayContainerID)
        let local = added(here, under: f.doc.spaces[0].todayContainerID, f.doc)
        let remote = added(there, under: f.doc.spaces[0].todayContainerID, f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(here.id, in: merged) != nil && item(there.id, in: merged) != nil)
        let children = item(f.doc.spaces[0].todayContainerID, in: merged)?.children ?? []
        #expect(Set(children) == [f.today.id, here.id, there.id] && children.count == 3)
    }

    /// ⇧⌘T after a ⌘-click group's ✕ builds the group again with its old id (ReopenClosedGroup). Sync keeps no list of
    /// deleted ids: an item is gone when the bundle both Macs were written from has it and one Mac has not. So a group
    /// built again is new against a bundle written after the ✕, and unchanged against one written before it. Either way it
    /// is there once, holding its links in its place, and the other Mac's changes stay; a group the other Mac closed stays
    /// gone, as any item does. No change to sync is needed; this test pins it.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1104"))
    func aGroupBuiltAgainByReopenSyncsOnce() {
        var original = SidebarDocument.fresh()
        let today = original.spaces[0].todayContainerID, pinned = original.spaces[0].pinnedContainerID
        let loose = SidebarItem.tab("https://example.com/loose", title: "Loose", parent: today)
        var group = SidebarItem.folder("Group 1", parent: today)
        group.linkGroup = true
        let l1 = SidebarItem.tab("https://example.com/l1", title: "L1", parent: group.id)
        let l2 = SidebarItem.tab("https://example.com/l2", title: "L2", parent: group.id)
        group.children = [l1.id, l2.id]
        original.items += [loose, group, l1, l2]
        original.items = original.items.map { it in
            var it = it
            if it.id == today { it.children = [loose.id, group.id] }
            return it
        }
        func lookup(_ doc: SidebarDocument) -> (UUID) -> SidebarItem? {
            let table = Dictionary(doc.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return { table[$0] }
        }

        // The ✕ on Group 1: its links go, the group with them, and the record ⇧⌘T builds it from. ⇧⌘T: Group 1 back in
        // its place, with both links.
        guard let record = ReopenClosedGroup.closing(group.id, item: lookup(original), isOpen: { _ in true }) else {
            Issue.record("set up: the ✕ on Group 1 keeps a record")
            return
        }
        let closed = without(group.id, without(l2.id, without(l1.id, original)))
        guard let back = ReopenClosedGroup.reopened(record, today: today, pinned: pinned, item: lookup(closed), inSpace: { _ in true },
                                                    inArchive: { _ in true }) else {
            Issue.record("set up: ⇧⌘T builds Group 1 again")
            return
        }
        var reopened = closed
        reopened.items += back.frames + [l1, l2].map { link in
            var link = link
            link.parentID = back.rows[link.id]
            return link
        }
        reopened.items = reopened.items.map { it in
            var it = it
            if it.id == back.parent { it.children.insert(contentsOf: back.top, at: back.index) }
            return it
        }
        #expect(item(group.id, in: reopened) == group && item(today, in: reopened)?.children == [loose.id, group.id],
                "set up: Group 1 as it was, with its id, in its place")

        func once(_ merged: SidebarDocument, _ label: String) {
            #expect(merged.items.filter { $0.id == group.id }.count == 1, "\(label): Group 1 once")
            #expect(item(group.id, in: merged)?.children == [l1.id, l2.id] && item(l1.id, in: merged)?.parentID == group.id,
                    "\(label): its links in it")
            let listed = item(today, in: merged)?.children ?? []
            #expect(listed.filter { $0 == group.id }.count == 1, "\(label): Today lists Group 1 once")
            #expect((listed.firstIndex(of: group.id) ?? -1) > (listed.firstIndex(of: loose.id) ?? .max),
                    "\(label): Group 1 after Loose")
        }
        let n = SidebarItem.tab("https://example.com/n", title: "N", parent: today)
        let opened = added(n, under: today, closed)

        // This Mac wrote a bundle between the ✕ and ⇧⌘T; the other Mac applied it and opened N. Against that bundle
        // Group 1 is new, on the other Mac and here.
        var merged = SidebarMerge.merge(base: closed, local: opened, remote: reopened)
        once(merged, "the other Mac")
        #expect(item(n.id, in: merged) != nil && item(group.id, in: merged)?.isLinkGroup == true,
                "the other Mac: N stays, and Group 1 is still a ⌘-click group")
        merged = SidebarMerge.merge(base: closed, local: reopened, remote: opened)
        once(merged, "here")
        #expect(item(n.id, in: merged) != nil, "here: N comes")

        // The other Mac never had that bundle and renamed Group 1, which keeps it as a plain folder: against the bundle
        // before the ✕, Group 1 built again is unchanged, and the other Mac's name stays, either way round.
        var renamed = original
        renamed.items = renamed.items.map { it in
            var it = it
            if it.id == group.id { it.title = "Research"; it.linkGroup = nil }
            return it
        }
        for (local, remote) in [(renamed, reopened), (reopened, renamed)] {
            merged = SidebarMerge.merge(base: original, local: local, remote: remote)
            once(merged, "renamed")
            #expect(item(group.id, in: merged)?.title == "Research", "renamed: Research")
        }

        // Both Macs built Group 1 again: once.
        once(SidebarMerge.merge(base: closed, local: reopened, remote: reopened), "both")

        // The other Mac closed Group 1 while ⇧⌘T built it here, both from the bundle before the ✕: it stays gone.
        merged = SidebarMerge.merge(base: original, local: reopened, remote: closed)
        #expect(item(group.id, in: merged) == nil && item(l1.id, in: merged) == nil, "closed there: gone")
    }

    /// Both Macs changed the same tab: the other Mac's bundle, the later one, wins.
    @Test func theOtherMacWinsAnItemBothChanged() {
        let f = Fixture()
        let local = retitled(f.first.id, "Mine", f.doc)
        let remote = retitled(f.first.id, "Theirs", f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.first.id, in: merged)?.tab?.savedTitle == "Theirs")
    }

    /// A folder both Macs put a tab into keeps both, and a tab taken out here stays out.
    @Test func aFolderChangedOnBothMacsKeepsBothChanges() {
        let f = Fixture()
        let here = SidebarItem.tab("https://example.com/here", title: "Here", parent: f.folder.id)
        let there = SidebarItem.tab("https://example.com/there", title: "There", parent: f.folder.id)
        let local = without(f.first.id, added(here, under: f.folder.id, f.doc))
        let remote = added(there, under: f.folder.id, f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.folder.id, in: merged)?.children == [f.second.id, here.id, there.id])
        #expect(item(f.first.id, in: merged) == nil)
    }

    /// A group colored here (Open folders on cards, `GroupColor`), one of Dia's 8 or a custom color, and renamed there
    /// keeps both changes.
    @Test(arguments: [GroupColor.blue, .custom(0x12A5A8)])
    func aGroupColoredHereAndRenamedThereKeepsBoth(color: GroupColor) {
        let f = Fixture()
        func edited(_ edit: (inout SidebarItem) -> Void) -> SidebarDocument {
            var d = f.doc
            d.items = d.items.map { it in
                var it = it
                if it.id == f.folder.id { edit(&it) }
                return it
            }
            return d
        }
        let local = edited { $0.groupColor = color }
        let remote = edited { $0.title = "Office" }
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.folder.id, in: merged)?.groupColor == color)
        #expect(item(f.folder.id, in: merged)?.title == "Office")
        let made = SidebarMerge.merge(base: f.doc, local: edited { $0.groupMaker = "claude" }, remote: remote)
        #expect(item(f.folder.id, in: made)?.groupMaker == "claude", "and the extension that made it")
    }

    /// A group given an icon here (Open folders on cards, `GroupIcon`) and renamed there keeps both changes.
    @Test func aGroupGivenAnIconHereAndRenamedThereKeepsBoth() {
        let f = Fixture()
        func edited(_ edit: (inout SidebarItem) -> Void) -> SidebarDocument {
            var d = f.doc
            d.items = d.items.map { it in
                var it = it
                if it.id == f.folder.id { edit(&it) }
                return it
            }
            return d
        }
        let local = edited { $0.groupIconKey = "custom-emoji-work" }
        let remote = edited { $0.title = "Office" }
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.folder.id, in: merged)?.groupIconKey == "custom-emoji-work")
        #expect(item(f.folder.id, in: merged)?.title == "Office")
    }

    @Test func nothingChangedHereTakesTheOtherMacsBundleAsItIs() {
        let f = Fixture()
        let remote = without(f.today.id, retitled(f.first.id, "Theirs", f.doc))
        #expect(SidebarMerge.merge(base: f.doc, local: f.doc, remote: remote) == remote)
    }

    @Test func aSpaceMadeHereAndASpaceDeletedThereBothCount() {
        let f = Fixture()
        var local = f.doc
        let made = SidebarDocument.fresh().spaces[0]
        local.spaces.append(made)
        local.spaceOrder.append(made.id)
        var remote = f.doc
        let other = SidebarDocument.fresh().spaces[0]
        remote.spaces.append(other)
        remote.spaceOrder.insert(other.id, at: 0)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(merged.spaceOrder == [other.id, f.doc.spaces[0].id, made.id])
        #expect(Set(merged.spaces.map(\.id)) == [other.id, f.doc.spaces[0].id, made.id])
    }

    /// A folder closed here while the other Mac put a tab in it: the tab is kept, in the list
    /// the folder was in, not dropped in the first space's Today by the store's repair.
    @Test func aTabPutInAFolderClosedHereGoesWhereTheFolderWas() {
        let f = Fixture()
        let pinned = f.doc.spaces[0].pinnedContainerID
        let local = without(f.second.id, without(f.first.id, without(f.folder.id, f.doc)))
        let there = SidebarItem.tab("https://example.com/there", title: "There", parent: f.folder.id)
        let remote = added(there, under: f.folder.id, f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.folder.id, in: merged) == nil && item(f.first.id, in: merged) == nil)
        #expect(item(there.id, in: merged)?.parentID == pinned)
        #expect(item(pinned, in: merged)?.children == [there.id])
    }

    /// Both Macs changed one space: the other Mac's, as for an item. One changed only here stays.
    @Test func theOtherMacWinsASpaceBothChanged() {
        let f = Fixture()
        var local = f.doc, remote = f.doc
        local.spaces[0].title = "Mine"
        remote.spaces[0].title = "Theirs"
        #expect(SidebarMerge.merge(base: f.doc, local: local, remote: remote).spaces[0].title == "Theirs")
        #expect(SidebarMerge.merge(base: f.doc, local: local, remote: f.doc).spaces[0].title == "Mine")
    }

    /// `doc` with the Today tab and a second Today tab made into a split, as SidebarStore.createSplit does:
    /// the split takes the first tab's place and both tabs move into it.
    func splitToday(_ f: Fixture, with other: SidebarItem, _ doc: SidebarDocument) -> (SidebarDocument, SidebarItem) {
        let todayID = f.doc.spaces[0].todayContainerID
        var split = SidebarItem.split(parent: todayID)
        split.children = [f.today.id, other.id]
        var d = doc
        d.items.append(split)
        d.items = d.items.map { it in
            var it = it
            if it.id == todayID { it.children = [split.id] + it.children.filter { $0 != f.today.id && $0 != other.id } }
            if it.id == f.today.id || it.id == other.id { it.parentID = split.id }
            return it
        }
        return (d, split)
    }

    func lookedAt(_ id: UUID, _ when: Date, _ doc: SidebarDocument) -> SidebarDocument {
        var d = doc
        d.items = d.items.map { it in
            guard it.id == id, var tab = it.tab else { return it }
            tab.timeLastActiveAt = when
            var it = it
            it.data = .tab(tab)
            return it
        }
        return d
    }

    /// The dead tab (X, 27 Nov 2026): a split made here, while the other Mac looked at its tabs or a
    /// page there changed its title. Each tab was the other Mac's, parent and all, so both went back to
    /// Today and the split stayed with no panes: a row with only a close button that did nothing,
    /// synced to every Mac. A move made here is kept with what the other Mac changed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/921")) func aSplitMadeHereKeepsItsPanesWhenTheOtherMacLookedAtThem() {
        let f = Fixture()
        let todayID = f.doc.spaces[0].todayContainerID
        let other = SidebarItem.tab("https://codepen.io/mcp", title: "MCP", parent: todayID)
        let base = added(other, under: todayID, f.doc)
        let (local, split) = splitToday(f, with: other, base)
        let seen = Date(timeIntervalSince1970: 1_800_000_000)
        let remote = lookedAt(f.today.id, seen, retitled(other.id, "MCP – CodePen", base))
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        #expect(item(split.id, in: merged)?.children == [f.today.id, other.id])
        #expect(item(f.today.id, in: merged)?.parentID == split.id && item(other.id, in: merged)?.parentID == split.id)
        #expect(item(todayID, in: merged)?.children == [split.id])
        #expect(item(other.id, in: merged)?.tab?.savedTitle == "MCP – CodePen")
        #expect(item(f.today.id, in: merged)?.tab?.timeLastActiveAt == seen)
    }

    /// The same the other way round: the split made there, the tabs looked at here.
    @Test(.bug("https://github.com/crabrowser/cra/issues/921")) func aSplitMadeThereKeepsItsPanesWhenThisMacLookedAtThem() {
        let f = Fixture()
        let todayID = f.doc.spaces[0].todayContainerID
        let other = SidebarItem.tab("https://codepen.io/mcp", title: "MCP", parent: todayID)
        let base = added(other, under: todayID, f.doc)
        let (remote, split) = splitToday(f, with: other, base)
        let local = lookedAt(f.today.id, Date(timeIntervalSince1970: 1_800_000_000), retitled(other.id, "MCP – CodePen", base))
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        #expect(item(split.id, in: merged)?.children == [f.today.id, other.id])
        #expect(item(todayID, in: merged)?.children == [split.id])
        #expect(item(other.id, in: merged)?.tab?.savedTitle == "MCP – CodePen")
    }

    /// A tab put in a folder here while its page changed title there: in the folder, with the new title.
    @Test(.bug("https://github.com/crabrowser/cra/issues/921")) func aTabMovedHereStaysMovedWhenItsPageChangedThere() {
        let f = Fixture()
        let todayID = f.doc.spaces[0].todayContainerID
        var local = f.doc
        local.items = local.items.map { it in
            var it = it
            if it.id == todayID { it.children = [] }
            if it.id == f.folder.id { it.children.append(f.today.id) }
            if it.id == f.today.id { it.parentID = f.folder.id }
            return it
        }
        let remote = retitled(f.today.id, "Today, renamed", f.doc)
        let merged = SidebarMerge.merge(base: f.doc, local: local, remote: remote)
        #expect(item(f.today.id, in: merged)?.parentID == f.folder.id)
        #expect(item(f.folder.id, in: merged)?.children == [f.first.id, f.second.id, f.today.id])
        #expect(item(todayID, in: merged)?.children == [])
        #expect(item(f.today.id, in: merged)?.tab?.savedTitle == "Today, renamed")
    }

    /// A page that navigated here while the other Mac only looked at the tab: the page is this Mac's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/921")) func aPageOpenedHereIsKeptWhenTheOtherMacOnlyLookedAtTheTab() {
        let f = Fixture()
        var local = f.doc
        local.items = local.items.map { it in
            guard it.id == f.today.id, var tab = it.tab else { return it }
            tab.url = "https://example.com/next"
            tab.savedTitle = "Next"
            var it = it
            it.data = .tab(tab)
            return it
        }
        let seen = Date(timeIntervalSince1970: 1_800_000_000)
        let remote = lookedAt(f.today.id, seen, f.doc)
        let tab = item(f.today.id, in: SidebarMerge.merge(base: f.doc, local: local, remote: remote))?.tab
        #expect(tab?.url == "https://example.com/next" && tab?.savedTitle == "Next" && tab?.timeLastActiveAt == seen)
    }

    /// Each Mac closed a different pane of a three-pane split: the one left takes the split's place.
    @Test(.bug("https://github.com/crabrowser/cra/issues/921")) func aSplitBothMacsLeftOnePaneGivesItsTabBack() {
        let f = Fixture()
        let todayID = f.doc.spaces[0].todayContainerID
        let a = SidebarItem.tab("https://example.com/a", title: "A", parent: todayID)
        let b = SidebarItem.tab("https://example.com/b", title: "B", parent: todayID)
        let (split2, split) = splitToday(f, with: a, added(b, under: todayID, added(a, under: todayID, f.doc)))
        var base = split2
        base.items = base.items.map { it in
            var it = it
            if it.id == split.id { it.children.append(b.id) }
            if it.id == todayID { it.children.removeAll { $0 == b.id } }
            if it.id == b.id { it.parentID = split.id }
            return it
        }
        let merged = SidebarMerge.merge(base: base, local: without(f.today.id, base), remote: without(a.id, base))
        #expect(item(split.id, in: merged) == nil)
        #expect(item(b.id, in: merged)?.parentID == todayID)
        #expect(item(todayID, in: merged)?.children == [b.id])
    }

    /// What a split left with one pane or none becomes, wherever it came from (a merge, a file an older
    /// Cra wrote): an empty one goes, one with a pane gives it its place. Two panes or more stay.
    @Test(.bug("https://github.com/crabrowser/cra/issues/921")) func thinSplitsCollapse() {
        let parent = UUID()
        var container = SidebarItem.container(.today(spaceID: UUID()), id: parent)
        var empty = SidebarItem.split(parent: parent)
        var single = SidebarItem.split(parent: parent)
        var pair = SidebarItem.split(parent: parent)
        let lone = SidebarItem.tab("https://example.com/lone", parent: single.id)
        let p1 = SidebarItem.tab("https://example.com/1", parent: pair.id)
        let p2 = SidebarItem.tab("https://example.com/2", parent: pair.id)
        let after = SidebarItem.tab("https://example.com/after", parent: parent)
        single.children = [lone.id]
        pair.children = [p1.id, p2.id]
        empty.children = []
        container.children = [empty.id, single.id, pair.id, after.id]
        var table = Dictionary(uniqueKeysWithValues: [container, empty, single, pair, lone, p1, p2, after].map { ($0.id, $0) })
        let changed = ThinSplits.collapse(&table)
        #expect(table[empty.id] == nil && table[single.id] == nil)
        #expect(table[parent]?.children == [lone.id, pair.id, after.id])
        #expect(table[lone.id]?.parentID == parent)
        #expect(table[pair.id]?.children == [p1.id, p2.id])
        #expect(changed == [empty.id, single.id, lone.id, parent])
        #expect(table[pair.id]?.parentID == parent && table[p1.id]?.parentID == pair.id)
        var again = table
        #expect(ThinSplits.collapse(&again).isEmpty && again == table)
    }

    @Test func listsMergeAroundTheItemAnAdditionFollows() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        #expect(SidebarMerge.mergeList(base: [a, b, c], local: [a, d, b, c], remote: [a, b, c, e]) == [a, d, b, c, e])
        #expect(SidebarMerge.mergeList(base: [a, b, c], local: [b, c], remote: [c, b, a]) == [c, b])
        #expect(SidebarMerge.mergeList(base: [a, b, c], local: [d, a, b, c], remote: [b, c]) == [d, b, c])
        #expect(SidebarMerge.mergeList(base: [a, b], local: [a, b], remote: [b, a]) == [b, a])
    }

    @Test func openingOrClosingAnotherTabDoesNotUndoAReorder() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), link = UUID()
        let base = [a, b, c, d], moved = [d, a, b, c], edited = [a, link, c, d]
        #expect(SidebarMerge.mergeList(base: base, local: moved, remote: edited) == [d, a, link, c])
        #expect(SidebarMerge.mergeList(base: base, local: edited, remote: moved) == [d, a, link, c])
        // Both reordered the surviving tabs. Keep the incoming order as for other conflicting edits.
        #expect(SidebarMerge.mergeList(base: base, local: moved, remote: [c, a, d]) == [c, a, d])
    }

    @Test func todayTabsKeepTheirPlacesWithoutACommonBundle() throws {
        let f = Fixture()
        let today = f.doc.spaces[0].todayContainerID
        let last = SidebarItem.tab("https://example.com/last", parent: today)
        let shared = added(last, under: today, f.doc)
        let active = SidebarItem.tab("https://example.com/active", parent: today)
        let link = SidebarItem.tab("https://example.com/link", parent: today)
        let there = SidebarItem.tab("https://example.com/there", parent: today)
        var local = shared
        // The bundle stores items by id. Only Today's children give their positions.
        local.items += [link, active]
        let order = [active.id, f.today.id, link.id, last.id]
        let index = try #require(local.items.firstIndex { $0.id == today })
        local.items[index].children = order
        local.sortItemsForSync()
        let remote = added(there, under: today, shared)
        let merged = SidebarMerge.mergeWithoutBase(local: local, remote: remote)
        #expect(item(today, in: merged)?.children == order + [there.id])
        let again = SidebarMerge.mergeWithoutBase(local: merged, remote: remote)
        #expect(item(today, in: again)?.children == order + [there.id])
    }

    @Test func historyKeepsTheLastFewBundlesNewestFirst() throws {
        var history = SyncHistory()
        let docs = (0..<(SyncHistory.limit + 2)).map { _ in SidebarDocument.fresh() }
        let ids = docs.map { _ in UUID() }
        for (id, doc) in zip(ids, docs) { history.remember(id, doc) }
        #expect(history.entries.count == SyncHistory.limit)
        #expect(history.document(for: ids.last!) == docs.last!)
        #expect(history.document(for: ids.first!) == nil && history.document(for: nil) == nil)
        history.remember(ids.last!, docs.first!)
        #expect(history.entries.count == SyncHistory.limit && history.document(for: ids.last!) == docs.first!)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let back = try d.decode(SyncHistory.self, from: e.encode(history))
        #expect(back.entries.map(\.id) == history.entries.map(\.id) && back.entries[0].document.items.count == history.entries[0].document.items.count)
    }

    /// A manifest names its bundle and the bundles it was written from; one from an older Cra
    /// names neither and is applied whole.
    @Test func aManifestNamesItsBundleAndItsParents() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let parents = [UUID(), UUID()], id = UUID()
        let m = SyncManifest(device: "Studio", deviceID: "id-Studio", writtenAt: t0, files: ["sidebar.json": "abc"], id: id, parentIDs: parents)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let back = try d.decode(SyncManifest.self, from: e.encode(m))
        #expect(back == m && back.id == id && back.parentIDs == parents)
        let old = Data(#"{"version":1,"device":"Studio","deviceID":"id-Studio","writtenAt":"2023-11-14T22:13:20Z","files":{"sidebar.json":"abc"}}"#.utf8)
        let decoded = try d.decode(SyncManifest.self, from: old)
        #expect(decoded.id == nil && decoded.parentIDs == nil && decoded.files == ["sidebar.json": "abc"])
        #expect(SyncHistory().base(for: decoded) == nil)
    }

    /// The other Mac wrote twice before this one looked: its newest bundle names the one before
    /// it first, which never reached here, then one this Mac has. The merge is against that one,
    /// the newest both have.
    @Test func theBaseIsTheNewestParentThisMacHas() {
        var history = SyncHistory()
        let older = SidebarDocument.fresh(), newer = SidebarDocument.fresh()
        let olderID = UUID(), newerID = UUID(), unseen = UUID()
        history.remember(olderID, older)
        history.remember(newerID, newer)
        #expect(history.ids == [newerID, olderID])
        func manifest(_ parents: [UUID]?) -> SyncManifest {
            SyncManifest(device: "Studio", deviceID: "id-Studio", writtenAt: Date(timeIntervalSince1970: 0), files: [:], id: UUID(), parentIDs: parents)
        }
        #expect(history.base(for: manifest([unseen, olderID, newerID])) == older)
        #expect(history.base(for: manifest([newerID, olderID])) == newer)
        #expect(history.base(for: manifest([unseen])) == nil && history.base(for: manifest(nil)) == nil)
    }

    /// A Mac in use writes a bundle at every change, so its last few were minutes (#1199). The bundle last applied from
    /// another Mac, and the newest of this Mac's that the other's manifest names, stay however many it writes, and the
    /// other Mac's next bundle has its base; a newer one named lets the older go.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1199")) func bundlesAnotherMacIsTiedToOutlastTheLimit() throws {
        var history = SyncHistory()
        let doc = SidebarDocument.fresh
        let theirs = UUID(), mine = UUID(), theirsDoc = doc(), mineDoc = doc()
        history.remember(theirs, theirsDoc, from: "user-2")
        history.remember(mine, mineDoc)
        func manifest(_ parents: [UUID]) -> SyncManifest {
            SyncManifest(device: "MacBook Pro", deviceID: "user-2", writtenAt: Date(timeIntervalSince1970: 0), files: [:], id: parents[0], parentIDs: parents)
        }
        let first = history.saw(manifest([UUID(), mine, theirs])), again = history.saw(manifest([UUID(), mine, theirs]))
        #expect(first && !again)
        for _ in 0..<(SyncHistory.limit * 3) { history.remember(UUID(), doc()) }
        #expect(history.entries.count == SyncHistory.limit + 2)
        #expect(history.base(for: manifest([UUID(), mine, theirs])) == mineDoc)
        #expect(history.base(for: manifest([UUID(), theirs])) == theirsDoc)
        let e = JSONEncoder(), back = try JSONDecoder().decode(SyncHistory.self, from: e.encode(history))
        #expect(back == history)

        // The other Mac names a newer bundle of this one's: the older goes with the next bundle written here.
        let newer = history.entries[0].id
        let named = history.saw(manifest([UUID(), newer, mine, theirs]))
        #expect(named && history.base(for: manifest([mine])) == mineDoc)
        history.remember(UUID(), doc())
        #expect(history.base(for: manifest([mine])) == nil && history.base(for: manifest([newer])) != nil)
        #expect(history.base(for: manifest([theirs])) == theirsDoc && history.listedBy == ["user-2": newer])
        let old = Data(#"{"entries":[]}"#.utf8)
        #expect(try JSONDecoder().decode(SyncHistory.self, from: old).appliedFrom == nil)
    }

    /// Tabs restored from the Archive right after an archive pass on the other Mac (#2165). Each restore is a bundle, so the
    /// one written after the pass fell out of that Mac's last few, and its restore bundle no longer named it: this Mac,
    /// which had applied it, merged against an older bundle that still had the tabs, read them as closed here, and the
    /// other Mac then took that deletion. Every later bundle from that Mac was written from the one applied here, so it
    /// is the base when it is newer than the parent found, and the restored tabs stay.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2165")) func aRestoreAfterManyBundlesMergesAgainstTheBundleAppliedFromThatMac() {
        let f = Fixture()
        let today = f.doc.spaces[0].todayContainerID
        // Before the pass: both Macs had the Today tab (this Mac wrote it, the other applied it).
        var history = SyncHistory()
        let before = UUID(), afterPass = UUID()
        history.remember(before, f.doc)
        // The other Mac's pass archived it; this Mac applied that bundle and changed nothing since.
        let archived = without(f.today.id, f.doc)
        history.remember(afterPass, archived, from: "mac-a")
        // The other Mac restored it, and wrote more bundles than its history keeps: the post-pass one isn't named.
        let restored = f.doc
        let unseen = (0..<SyncHistory.limit).map { _ in UUID() }
        let restore = SyncManifest(device: "Mac A", deviceID: "mac-a", writtenAt: Date(timeIntervalSince1970: 0), files: [:],
                                   id: unseen[0], parentIDs: unseen + [before])
        let base = history.base(for: restore)
        #expect(base == archived)
        let merged = SidebarMerge.merge(base: base ?? f.doc, local: archived, remote: restored)
        #expect(item(today, in: merged)?.children.contains(f.today.id) == true)

        // A parent named that is newer here than the bundle applied from that Mac is the base, as before.
        let wroteHere = UUID(), hereDoc = without(f.second.id, archived)
        history.remember(wroteHere, hereDoc)
        let named = SyncManifest(device: "Mac A", deviceID: "mac-a", writtenAt: Date(timeIntervalSince1970: 0), files: [:],
                                 id: UUID(), parentIDs: [UUID(), wroteHere, before])
        #expect(history.base(for: named) == hereDoc)
        // Another Mac's bundle isn't tied to what came from this one.
        let other = SyncManifest(device: "Mac C", deviceID: "mac-c", writtenAt: Date(timeIntervalSince1970: 0), files: [:],
                                 id: UUID(), parentIDs: [UUID(), before])
        #expect(history.base(for: other) == f.doc)
        // With no parent in common (that Mac's history started over), there is still no base: nothing is deleted.
        let fresh = SyncManifest(device: "Mac A", deviceID: "mac-a", writtenAt: Date(timeIntervalSince1970: 0), files: [:],
                                 id: UUID(), parentIDs: [UUID()])
        #expect(history.base(for: fresh) == nil)
        // Fewer newer bundles than the history keeps, yet the applied one isn't named: that Mac didn't grow from it (its
        // data folder put back from a backup), so the parent named stays the base, and nothing it lacks reads as closed.
        let backup = SyncManifest(device: "Mac A", deviceID: "mac-a", writtenAt: Date(timeIntervalSince1970: 0), files: [:],
                                  id: UUID(), parentIDs: [UUID(), UUID(), before])
        #expect(history.base(for: backup) == f.doc)

        // Easels the same way: the bundle applied from that Mac, when it has easels and is newer than the one named.
        var easels = SyncHistory()
        let kept = Easel(id: UUID(), title: "Kept"), gone = Easel(id: UUID(), title: "Gone")
        easels.remember(before, f.doc, easels: [kept, gone])
        easels.remember(afterPass, archived, easels: [kept], from: "mac-a")
        var later = restore
        later.easelParentIDs = unseen + [before]
        #expect(easels.baseEasels(for: later)?.map(\.id) == [kept.id])
        later.easelParentIDs = [UUID()]
        #expect(easels.baseEasels(for: later) == nil)
    }

    /// No bundle both Macs had (#1199): the other Mac's put together with this one, nothing deleted. Pinned tabs made
    /// here stay, so do the other Mac's new tabs, and an item both have is the other Mac's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1199")) func withoutABaseNothingIsDeleted() {
        let f = Fixture()
        let space = f.doc.spaces[0]
        let pin = SidebarItem.tab("https://example.com/pin", title: "Pin", parent: space.pinnedContainerID)
        let there = SidebarItem.tab("https://example.com/there", title: "There", parent: space.todayContainerID)
        let local = without(f.second.id, added(pin, under: space.pinnedContainerID, f.doc))
        let remote = retitled(f.first.id, "Renamed there", added(there, under: space.todayContainerID, f.doc))
        let merged = SidebarMerge.mergeWithoutBase(local: local, remote: remote)
        #expect(ids(merged).isSuperset(of: ids(local).union(ids(remote))))
        #expect(item(space.pinnedContainerID, in: merged)?.children.contains(pin.id) == true)
        #expect(item(space.todayContainerID, in: merged)?.children.contains(there.id) == true)
        #expect(item(f.first.id, in: merged)?.tab?.savedTitle == "Renamed there")
        #expect(item(f.folder.id, in: merged)?.children.contains(f.second.id) == true)

        var here = AppSettings(), theirs = AppSettings()
        here.fadeUnloadedPinnedTabs = true
        theirs.showToolbar = true
        let settings = SettingsMerge.mergeWithoutBase(local: here, remote: theirs)
        #expect(settings.fadeUnloadedPinnedTabs && settings.showToolbar)
    }

    /// Both Macs changed the profile list: each profile made, renamed or removed on either is kept so. The other Mac's
    /// list replaced this one's, and repair then put the spaces of a profile made here on Default, with Default's
    /// cookies and sign-ins (#1359).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1359"))
    func profilesChangedOnBothMacsKeepBoth() {
        let f = Fixture()
        var base = f.doc
        let shared = BrowserProfile(id: UUID(), name: "Shared")
        base.profiles = [shared]
        let work = BrowserProfile(id: UUID(), name: "Work"), home = BrowserProfile(id: UUID(), name: "Home")
        var local = base
        local.profiles = [BrowserProfile(id: shared.id, name: "Shared Here"), work]
        local.spaces[0].profileID = work.id
        var remote = base
        remote.profiles = [shared, home]
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        #expect(Set(merged.profiles?.map(\.name) ?? []) == ["Shared Here", "Work", "Home"])
        #expect(merged.spaces[0].profileID == work.id)
        // A profile removed on one Mac stays removed.
        var removed = base
        removed.profiles = [home]
        #expect(SidebarMerge.merge(base: base, local: removed, remote: remote).profiles?.map(\.name) == ["Home"])
        // From before profiles (none in any of the three), there are still none.
        #expect(SidebarMerge.merge(base: f.doc, local: retitled(f.first.id, "A", f.doc), remote: retitled(f.second.id, "B", f.doc)).profiles == nil)
    }

    /// A ⌘-click link group renamed here becomes a folder of the user's own (rename clears linkGroup); the other Mac
    /// opening a link into it made it a link group again under the new name, one that could dissolve (#1359).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1359"))
    func aLinkGroupRenamedHereStaysAFolder() {
        let f = Fixture()
        var base = f.doc
        base.items = base.items.map { it in
            var it = it
            if it.id == f.folder.id { it.linkGroup = true; it.linkGroupSource = f.today.id }
            return it
        }
        var local = base
        local.items = local.items.map { it in
            var it = it
            if it.id == f.folder.id { it.title = "Reading"; it.linkGroup = nil; it.linkGroupSource = nil }
            return it
        }
        let link = SidebarItem.tab("https://example.com/link", title: "Link", parent: f.folder.id)
        let remote = added(link, under: f.folder.id, base)
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        let group = item(f.folder.id, in: merged)
        #expect(group?.title == "Reading")
        #expect(group?.linkGroup == nil && group?.linkGroupSource == nil)
        #expect(group?.children.contains(link.id) == true)
    }

    /// Default renamed here (#666) is kept when the other Mac's bundle never touched it, and the other Mac's rename wins
    /// when only it changed the name (#1359).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1359"))
    func theDefaultProfilesNameRenamedHereIsKept() {
        let f = Fixture()
        var local = retitled(f.first.id, "Mine", f.doc)
        local.defaultProfileName = "Personal"
        let remote = retitled(f.second.id, "Theirs", f.doc)
        #expect(SidebarMerge.merge(base: f.doc, local: local, remote: remote).defaultProfileName == "Personal")
        var renamedThere = remote
        renamedThere.defaultProfileName = "Home"
        #expect(SidebarMerge.merge(base: f.doc, local: retitled(f.first.id, "Mine", f.doc), remote: renamedThere).defaultProfileName == "Home")
    }

    private func treeIntegrityProblems(_ doc: SidebarDocument, allowDetached: Bool = false) -> [String] {
        let all = Dictionary(doc.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let containers = Set(doc.spaces.flatMap { [$0.favoritesContainerID, $0.pinnedContainerID, $0.todayContainerID] })
        func name(_ id: UUID) -> String { String(id.uuidString.prefix(8)) }
        var problems: [String] = []
        var listedBy: [UUID: UUID] = [:]
        for (id, it) in all {
            for c in it.children {
                if let other = listedBy[c], other != id { problems.append("\(name(c)) is listed by both \(name(other)) and \(name(id))") }
                listedBy[c] = id
                guard let child = all[c] else { problems.append("\(name(id)) lists missing item \(name(c))"); continue }
                if child.parentID != id { problems.append("\(name(c)) is listed by \(name(id)) but points at \(child.parentID.map(name) ?? "nothing")") }
            }
            if Set(it.children).count != it.children.count { problems.append("\(name(id)) lists a child twice") }
            if it.isSplit, it.children.filter({ all[$0]?.isTab == true }).count < 2 {
                problems.append("split \(name(id)) has fewer than 2 panes")
            }
        }
        for (id, it) in all {
            if let p = it.parentID {
                if all[p] == nil { problems.append("\(name(id)) points at missing parent \(name(p))") }
                else if listedBy[id] == nil { problems.append("\(name(id)) is not listed by its parent \(name(p))") }
            } else if it.container == nil && !allowDetached {
                problems.append("\(name(id)) hangs under nothing")
            }
            var seen: Set<UUID> = [id]
            var up = it.parentID
            var root = id
            var hitCycle = false
            while let p = up {
                guard seen.insert(p).inserted else {
                    problems.append("\(name(id)) is inside its own subtree")
                    hitCycle = true
                    break
                }
                root = p
                up = all[p]?.parentID
            }
            if !hitCycle && !allowDetached && it.container == nil && !containers.contains(root) {
                problems.append("\(name(id)) does not reach a space container")
            }
        }
        return problems.sorted()
    }

    private func moved(_ id: UUID, under newParent: UUID, in doc: SidebarDocument) -> SidebarDocument {
        var d = doc
        let oldParent = d.items.first { $0.id == id }?.parentID
        d.items = d.items.map { it in
            var it = it
            if it.id == oldParent { it.children.removeAll { $0 == id } }
            if it.id == newParent, !it.children.contains(id) { it.children.append(id) }
            if it.id == id { it.parentID = newParent }
            return it
        }
        return d
    }

    private func twoFolderBase() -> (doc: SidebarDocument, pinned: UUID, f1: SidebarItem, f2: SidebarItem, t1: SidebarItem, t2: SidebarItem) {
        var doc = SidebarDocument.fresh()
        let pinned = doc.spaces[0].pinnedContainerID
        var f1 = SidebarItem.folder("F1", parent: pinned)
        var f2 = SidebarItem.folder("F2", parent: pinned)
        let t1 = SidebarItem.tab("https://example.com/1", title: "T1", parent: f1.id)
        let t2 = SidebarItem.tab("https://example.com/2", title: "T2", parent: f2.id)
        f1.children = [t1.id]
        f2.children = [t2.id]
        doc.items += [f1, f2, t1, t2]
        doc.items = doc.items.map { it in
            var it = it
            if it.id == pinned { it.children = [f1.id, f2.id] }
            return it
        }
        return (doc, pinned, f1, f2, t1, t2)
    }

    /// Both Macs concurrently move two sibling folders inside each other: without cycle breaking,
    /// both vanish from their container into a detached F1 <-> F2 cycle.
    @Test func concurrentCrossMoveBreaksCycleAndKeepsRemoteMove() {
        let s = twoFolderBase()
        let local = moved(s.f1.id, under: s.f2.id, in: s.doc)
        let remote = moved(s.f2.id, under: s.f1.id, in: s.doc)
        let merged = SidebarMerge.merge(base: s.doc, local: local, remote: remote)
        #expect(treeIntegrityProblems(merged).isEmpty)
        #expect(item(s.f1.id, in: merged)?.parentID == s.pinned)
        #expect(item(s.f2.id, in: merged)?.parentID == s.f1.id)
        #expect(item(s.pinned, in: merged)?.children == [s.f1.id])
        #expect(item(s.f1.id, in: merged)?.children == [s.t1.id, s.f2.id])
        #expect(item(s.f2.id, in: merged)?.children == [s.t2.id])
        #expect(item(s.t1.id, in: merged)?.parentID == s.f1.id)
        #expect(item(s.t2.id, in: merged)?.parentID == s.f2.id)
    }

    @Test func concurrentCrossMoveMirrorBreaksCycleAndKeepsRemoteMove() {
        let s = twoFolderBase()
        let local = moved(s.f2.id, under: s.f1.id, in: s.doc)
        let remote = moved(s.f1.id, under: s.f2.id, in: s.doc)
        let merged = SidebarMerge.merge(base: s.doc, local: local, remote: remote)
        #expect(treeIntegrityProblems(merged).isEmpty)
        #expect(item(s.f2.id, in: merged)?.parentID == s.pinned)
        #expect(item(s.f1.id, in: merged)?.parentID == s.f2.id)
        #expect(item(s.pinned, in: merged)?.children == [s.f2.id])
        #expect(item(s.f2.id, in: merged)?.children == [s.t2.id, s.f1.id])
        #expect(item(s.f1.id, in: merged)?.children == [s.t1.id])
        #expect(item(s.t1.id, in: merged)?.parentID == s.f1.id)
        #expect(item(s.t2.id, in: merged)?.parentID == s.f2.id)
    }

    @Test func concurrentThreeNodeCycleBreaksDeterministically() {
        let s = twoFolderBase()
        var f3 = SidebarItem.folder("F3", parent: s.pinned)
        let t3 = SidebarItem.tab("https://example.com/3", title: "T3", parent: f3.id)
        f3.children = [t3.id]
        let base = added(t3, under: f3.id, added(f3, under: s.pinned, s.doc))

        let local = moved(s.f1.id, under: s.f2.id, in: base)
        let remote = moved(f3.id, under: s.f1.id, in: moved(s.f2.id, under: f3.id, in: base))
        let merged = SidebarMerge.merge(base: base, local: local, remote: remote)
        #expect(treeIntegrityProblems(merged).isEmpty)
        #expect(item(s.f1.id, in: merged)?.parentID == s.pinned)
        #expect(item(s.f2.id, in: merged)?.parentID == f3.id)
        #expect(item(f3.id, in: merged)?.parentID == s.f1.id)
        #expect(ids(merged).isSuperset(of: [s.f1.id, s.f2.id, f3.id, s.t1.id, s.t2.id, t3.id]))

        // Two local moves vs one remote move: remote's move survives, and result is deterministic.
        let localTwo = moved(s.f2.id, under: f3.id, in: moved(s.f1.id, under: s.f2.id, in: base))
        let remoteOne = moved(f3.id, under: s.f1.id, in: base)
        let mergedTwo = SidebarMerge.merge(base: base, local: localTwo, remote: remoteOne)
        let mergedTwoAgain = SidebarMerge.merge(base: base, local: localTwo, remote: remoteOne)
        #expect(treeIntegrityProblems(mergedTwo).isEmpty)
        #expect(item(f3.id, in: mergedTwo)?.parentID == s.f1.id)
        #expect(mergedTwo == mergedTwoAgain)
    }

    @Test func concurrentCycleWithDeletedBaseParentFallsBackToSurvivingAncestor() {
        var doc = SidebarDocument.fresh()
        let space2Doc = SidebarDocument.fresh()
        let space2 = space2Doc.spaces[0]
        doc.spaces.append(space2)
        doc.spaceOrder.append(space2.id)
        doc.items += space2Doc.items
        let space1Pinned = doc.spaces[0].pinnedContainerID
        let space2Pinned = space2.pinnedContainerID

        var outer = SidebarItem.folder("Outer", parent: space2Pinned)
        var inner = SidebarItem.folder("Inner", parent: outer.id)
        var f1 = SidebarItem.folder("F1", parent: inner.id)
        var f2 = SidebarItem.folder("F2", parent: space1Pinned)
        let t1 = SidebarItem.tab("https://example.com/1", title: "T1", parent: f1.id)
        let t2 = SidebarItem.tab("https://example.com/2", title: "T2", parent: f2.id)
        f1.children = [t1.id]
        f2.children = [t2.id]
        inner.children = [f1.id]
        outer.children = [inner.id]
        doc.items += [outer, inner, f1, f2, t1, t2]
        doc.items = doc.items.map { it in
            var it = it
            if it.id == space2Pinned { it.children = [outer.id] }
            if it.id == space1Pinned { it.children = [f2.id] }
            return it
        }

        // Local moves F1 under F2; remote moves F2 under F1 and deletes Inner (leaving Outer).
        let local = moved(f1.id, under: f2.id, in: doc)
        let remote = without(inner.id, moved(f2.id, under: f1.id, in: doc))
        let merged = SidebarMerge.merge(base: doc, local: local, remote: remote)
        #expect(treeIntegrityProblems(merged).isEmpty)
        #expect(item(inner.id, in: merged) == nil)
        #expect(item(f1.id, in: merged)?.parentID == outer.id)
        #expect(item(f2.id, in: merged)?.parentID == f1.id)
        #expect(item(outer.id, in: merged)?.children == [f1.id])
        #expect(item(t1.id, in: merged)?.parentID == f1.id)
        #expect(item(t2.id, in: merged)?.parentID == f2.id)
    }

    @Test func selfCycleOrphanCycleAndCorruptedRemoteTerminateWithoutCycles() {
        // Self-cycle in remote with no base: falls back to local's safe parent.
        let s = twoFolderBase()
        var selfCycleRemote = s.doc
        selfCycleRemote.items = selfCycleRemote.items.map { it in
            var it = it
            if it.id == s.f1.id { it.parentID = s.f1.id; it.children.append(s.f1.id) }
            return it
        }
        let selfMerged = SidebarMerge.mergeWithoutBase(local: s.doc, remote: selfCycleRemote)
        #expect(treeIntegrityProblems(selfMerged).isEmpty)
        #expect(item(s.f1.id, in: selfMerged)?.parentID == s.pinned)
        #expect(item(s.t1.id, in: selfMerged)?.parentID == s.f1.id)

        // Two-node cycle in remote with no base.
        var twoCycleRemote = s.doc
        twoCycleRemote.items = twoCycleRemote.items.map { it in
            var it = it
            if it.id == s.f1.id { it.parentID = s.f2.id }
            if it.id == s.f2.id { it.parentID = s.f1.id }
            return it
        }
        let twoMerged = SidebarMerge.mergeWithoutBase(local: s.doc, remote: twoCycleRemote)
        #expect(treeIntegrityProblems(twoMerged).isEmpty)
        #expect(ids(twoMerged).isSuperset(of: [s.f1.id, s.f2.id, s.t1.id, s.t2.id]))

        // Self-cycle present in base/local/remote with no surviving ancestor: clears parentID for repair().
        var detachedBase = s.doc
        detachedBase.items = detachedBase.items.map { it in
            var it = it
            if it.id == s.pinned { it.children = [] }
            if it.id == s.f1.id { it.parentID = s.f1.id }
            return it
        }
        let detachedMerged = SidebarMerge.merge(base: detachedBase, local: detachedBase, remote: detachedBase)
        let detachedProblems = treeIntegrityProblems(detachedMerged, allowDetached: true)
        #expect(detachedProblems.isEmpty)
        #expect(item(s.f1.id, in: detachedMerged)?.parentID == nil)
        #expect(item(s.t1.id, in: detachedMerged)?.parentID == s.f1.id)

        // Orphan reparenting creates a cycle: F2 points at deleted A whose base parent is F1,
        // while remote moved F1 under F2.
        let deletedA = SidebarItem.folder("DeletedA", parent: s.f1.id)
        var orphanBase = s.doc
        orphanBase.items.append(deletedA)
        orphanBase.items = orphanBase.items.map { it in
            var it = it
            if it.id == s.f1.id { it.children.append(deletedA.id) }
            return it
        }
        var orphanLocal = without(deletedA.id, orphanBase)
        orphanLocal.items = orphanLocal.items.map { it in
            var it = it
            if it.id == s.f2.id { it.parentID = deletedA.id }
            return it
        }
        let orphanRemote = without(deletedA.id, moved(s.f1.id, under: s.f2.id, in: orphanBase))
        let orphanMerged = SidebarMerge.merge(base: orphanBase, local: orphanLocal, remote: orphanRemote)
        #expect(treeIntegrityProblems(orphanMerged).isEmpty)
        #expect(ids(orphanMerged).isSuperset(of: [s.f1.id, s.f2.id, s.t1.id, s.t2.id]))

        // Corrupted remote makes F2 -> F1 when base was pinned -> F2 -> F1.
        let nestedBase = moved(s.f1.id, under: s.f2.id, in: s.doc)
        var corruptRemote = nestedBase
        corruptRemote.items = corruptRemote.items.map { it in
            var it = it
            if it.id == s.f2.id { it.parentID = s.f1.id }
            return it
        }
        let corruptMerged = SidebarMerge.merge(base: nestedBase, local: nestedBase, remote: corruptRemote)
        #expect(treeIntegrityProblems(corruptMerged).isEmpty)
        #expect(item(s.f2.id, in: corruptMerged)?.parentID == s.pinned)
        #expect(item(s.f1.id, in: corruptMerged)?.parentID == s.f2.id)

        // Two disjoint concurrent cycles in the same merge both break cleanly.
        var g1 = SidebarItem.folder("G1", parent: s.pinned)
        var g2 = SidebarItem.folder("G2", parent: s.pinned)
        let tg1 = SidebarItem.tab("https://example.com/g1", title: "TG1", parent: g1.id)
        let tg2 = SidebarItem.tab("https://example.com/g2", title: "TG2", parent: g2.id)
        g1.children = [tg1.id]
        g2.children = [tg2.id]
        let disjointBase = added(tg2, under: g2.id, added(tg1, under: g1.id, added(g2, under: s.pinned, added(g1, under: s.pinned, s.doc))))
        let disjointLocal = moved(g1.id, under: g2.id, in: moved(s.f1.id, under: s.f2.id, in: disjointBase))
        let disjointRemote = moved(g2.id, under: g1.id, in: moved(s.f2.id, under: s.f1.id, in: disjointBase))
        let disjointMerged = SidebarMerge.merge(base: disjointBase, local: disjointLocal, remote: disjointRemote)
        #expect(treeIntegrityProblems(disjointMerged).isEmpty)
        #expect(item(s.f1.id, in: disjointMerged)?.parentID == s.pinned)
        #expect(item(s.f2.id, in: disjointMerged)?.parentID == s.f1.id)
        #expect(item(g1.id, in: disjointMerged)?.parentID == s.pinned)
        #expect(item(g2.id, in: disjointMerged)?.parentID == g1.id)

        // Deep chain (> 64 folders) ending in a concurrent cross-move cycle still breaks cleanly.
        var deepBase = SidebarDocument.fresh()
        let deepPinned = deepBase.spaces[0].pinnedContainerID
        var prev = deepPinned
        for i in 0..<70 {
            let folder = SidebarItem.folder("D\(i)", parent: prev)
            deepBase = added(folder, under: prev, deepBase)
            prev = folder.id
        }
        let d1 = SidebarItem.folder("Leaf1", parent: prev)
        let d2 = SidebarItem.folder("Leaf2", parent: prev)
        deepBase = added(d2, under: prev, added(d1, under: prev, deepBase))
        let deepLocal = moved(d1.id, under: d2.id, in: deepBase)
        let deepRemote = moved(d2.id, under: d1.id, in: deepBase)
        let deepMerged = SidebarMerge.merge(base: deepBase, local: deepLocal, remote: deepRemote)
        #expect(treeIntegrityProblems(deepMerged).isEmpty)
        #expect(item(d1.id, in: deepMerged)?.parentID == prev)
        #expect(item(d2.id, in: deepMerged)?.parentID == d1.id)

        // Corrupted container parent forming a cycle with a folder clears the container's parentID.
        var corruptContainerRemote = s.doc
        corruptContainerRemote.items = corruptContainerRemote.items.map { it in
            var it = it
            if it.id == s.pinned { it.parentID = s.f1.id }
            return it
        }
        let corruptContainerMerged = SidebarMerge.merge(base: s.doc, local: s.doc, remote: corruptContainerRemote)
        #expect(treeIntegrityProblems(corruptContainerMerged).isEmpty)
        #expect(item(s.pinned, in: corruptContainerMerged)?.parentID == nil)
        #expect(item(s.f1.id, in: corruptContainerMerged)?.parentID == s.pinned)
    }
}
