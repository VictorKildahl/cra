import CraCore
import Foundation
import Testing

/// Settings ▸ Links ▸ "Group links you ⌘-click" (after Dia): where a ⌘-clicked link's tab goes.
struct LinkGroupFolderTests {
    let space = UUID()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func tab(_ parent: UUID, from referrer: UUID? = nil) -> SidebarItem {
        var t = SidebarItem.tab("https://example.com", title: "t", parent: parent)
        t.createdAt = t0
        if case .tab(var d) = t.data { d.referrerID = referrer; t.data = .tab(d) }
        return t
    }

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    /// Today and Pinned, where each ⌘-clicked link's tab goes where `plan` says, as SidebarStore.linkGroupSlot puts it,
    /// with the tab it came from as its opener.
    struct Clicks {
        var items: [UUID: SidebarItem] = [:]
        let today: UUID, pinned: UUID

        init(space: UUID) {
            let t = SidebarItem.container(.today(spaceID: space)), p = SidebarItem.container(.pinned(spaceID: space))
            today = t.id
            pinned = p.id
            items[t.id] = t
            items[p.id] = p
        }

        @discardableResult
        mutating func add(_ item: SidebarItem) -> UUID {
            items[item.id] = item
            if let p = item.parentID { items[p]!.children.append(item.id) }
            return item.id
        }

        @discardableResult
        mutating func tab(_ url: String, in parent: UUID, from referrer: UUID? = nil) -> UUID {
            var t = SidebarItem.tab(url, parent: parent)
            if case .tab(var d) = t.data { d.referrerID = referrer; t.data = .tab(d) }
            return add(t)
        }

        @discardableResult
        mutating func click(_ url: String, from source: UUID) -> UUID {
            var link = SidebarItem.tab(url, parent: nil)
            if case .tab(var d) = link.data { d.referrerID = source; link.data = .tab(d) }
            let plan = LinkGroupFolder.plan(source: source, item: { items[$0] }, folderTitles: [], today: today, pending: nil)
            switch plan {
            case .append(let folder, let index):
                link.parentID = folder
                items[folder]!.children.insert(link.id, at: index)
            case .group(let parent, let index, let name):
                let row = LinkGroupFolder.row(of: source, item: { items[$0] })
                var group = SidebarItem.folder(name, parent: parent)
                group.linkGroup = true
                group.children = [row, link.id]
                items[group.id] = group
                items[parent]!.children[index] = group.id
                items[row]!.parentID = group.id
                link.parentID = group.id
            case .none, .gather:
                Issue.record("\(url) got \(plan)")
            }
            items[link.id] = link
            return link.id
        }

        /// The rows of `parent` by their tabs' addresses.
        func order(_ parent: UUID) -> [String] { items[parent]!.children.map { items[$0]?.tab?.url ?? "?" } }
    }

    /// A loose Today tab: a new "Group N" folder in its place, the tab and then the link's in it (Dia 1.58.1).
    @Test func aTodayTabStartsAGroupInItsPlace() {
        var today = SidebarItem.container(.today(spaceID: space))
        let a = tab(today.id), source = tab(today.id)
        today.children = [a.id, source.id]
        let plan = LinkGroupFolder.plan(source: source.id, item: lookup([today, a, source]), folderTitles: ["Group 1", "Work"],
                                       today: today.id, pending: nil)
        #expect(plan == .group(parent: today.id, index: 1, name: "Group 2"))
    }

    /// A tab already in a link group sends its links after its list: here the group's end, after the link it opened first.
    @Test func aTabInAGroupAddsAfterItsList() {
        var today = SidebarItem.container(.today(spaceID: space))
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        let source = tab(group.id)
        let first = tab(group.id, from: source.id)
        group.children = [source.id, first.id]
        today.children = [group.id]
        #expect(LinkGroupFolder.plan(source: source.id, item: lookup([today, group, source, first]), folderTitles: ["Group 1"],
                                    today: today.id, pending: nil)
                == .append(folder: group.id, index: 2))
    }

    /// In a ⌘-click group a tab's links go after its whole list too, the tabs it opened and the tabs those opened, as
    /// Dia 1.60.1's group reads A, 1, 1a, 1b, 2, 3. Before, every link went to the group's end.
    @Test func aGroupReadsAsOneListPerTab() throws {
        var c = Clicks(space: space)
        let a = c.add(.tab("A", parent: c.today))
        let one = c.click("1", from: a)
        c.click("2", from: a)
        c.click("1a", from: one)
        c.click("1b", from: one)
        c.click("3", from: a)
        let group = try #require(c.items[a]?.parentID)
        #expect(c.order(group) == ["A", "1", "1a", "1b", "2", "3"])
    }

    /// In a ⌘-click group too: A ⌘-clicks 1 and 2, 1 ⌘-clicks 1a and 1b, A ⌘-clicks 3, and 1 closes. 1a and 1b then end
    /// A's list, so A's next link goes right below A, as Arc 1.177.0 puts it in Today. Dia 1.60.1's group puts it after 3.
    @Test func aClosedTabsLinksEndItsOpenersListInAGroup() throws {
        var c = Clicks(space: space)
        let a = c.add(.tab("A", parent: c.today))
        let one = c.click("1", from: a)
        c.click("2", from: a)
        c.click("1a", from: one)
        c.click("1b", from: one)
        c.click("3", from: a)
        let group = try #require(c.items[a]?.parentID)
        c.items[group]!.children.removeAll { $0 == one }
        c.items[one] = nil
        c.click("3*", from: a)
        #expect(c.order(group) == ["A", "3*", "1a", "1b", "2", "3"])
    }

    /// A pinned tab's ⌘-click group (#999) lines up its links as a Today tab's group does: the pinned tab's next link goes
    /// after the list of the newest tab it opened in the group, not at the group's end past Z, a tab it didn't open.
    @Test func aPinnedTabsGroupLinesUpItsLinks() {
        var c = Clicks(space: space)
        let p = c.tab("P", in: c.pinned)
        var group = SidebarItem.folder("Group 1", parent: c.today)
        group.linkGroup = true
        group.linkGroupSource = p
        let g = c.add(group)
        let one = c.tab("1", in: g, from: p)
        c.tab("2", in: g, from: p)
        c.tab("Z", in: g)
        c.click("1a", from: one)
        c.click("1b", from: one)
        c.click("3", from: p)
        #expect(c.order(g) == ["1", "1a", "1b", "2", "3", "Z"])
    }

    /// A plain folder's tabs and the panes of a split in one aren't grouped, nor a pinned split's panes, whose links don't
    /// wait for a second one as a pinned tab's do.
    @Test func otherTabsAreNotGrouped() {
        var today = SidebarItem.container(.today(spaceID: space))
        var folder = SidebarItem.folder("Reading", parent: today.id)
        let inFolder = tab(folder.id)
        var split = SidebarItem.split(parent: folder.id)
        let pane = tab(split.id)
        split.children = [pane.id]
        folder.children = [inFolder.id, split.id]
        today.children = [folder.id]
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var pinnedSplit = SidebarItem.split(parent: pinned.id)
        let pinnedPane = tab(pinnedSplit.id)
        pinnedSplit.children = [pinnedPane.id]
        pinned.children = [pinnedSplit.id]
        let item = lookup([today, folder, inFolder, split, pane, pinned, pinnedSplit, pinnedPane])
        for id in [inFolder.id, pane.id, pinnedPane.id] {
            #expect(LinkGroupFolder.plan(source: id, item: item, folderTitles: [], today: today.id, pending: nil) == .none)
        }
        #expect(!LinkGroupFolder.waitsForASecondLink(source: pinnedPane.id, item: item))
    }

    /// A pane of a split in Today (#1339): the whole split takes the tab's place, as one row: "Group N" in the split's
    /// place with the split and then the link's tab in it. A pane of a split inside a ⌘-click group sends its links after
    /// its split's list, as a tab there does: the panes share one list, so a link from either goes after the one q0 opened.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1339"))
    func aSplitsPaneGroupsTheWholeSplit() {
        var today = SidebarItem.container(.today(spaceID: space))
        let a = tab(today.id)
        var split = SidebarItem.split(parent: today.id)
        let left = tab(split.id), right = tab(split.id)
        split.children = [left.id, right.id]
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        var inner = SidebarItem.split(parent: group.id)
        let q0 = tab(inner.id), q1 = tab(inner.id)
        inner.children = [q0.id, q1.id]
        let linked = tab(group.id, from: q0.id)
        group.children = [inner.id, linked.id]
        today.children = [a.id, split.id, group.id]
        let item = lookup([today, a, split, left, right, group, inner, q0, q1, linked])
        for pane in [left.id, right.id] {
            #expect(LinkGroupFolder.plan(source: pane, item: item, folderTitles: ["Group 1"], today: today.id, pending: nil)
                    == .group(parent: today.id, index: 1, name: "Group 2"))
            #expect(!LinkGroupFolder.waitsForASecondLink(source: pane, item: item))
        }
        for pane in [q0.id, q1.id] {
            #expect(LinkGroupFolder.plan(source: pane, item: item, folderTitles: ["Group 1"], today: today.id, pending: nil)
                    == .append(folder: group.id, index: 2))
        }
    }

    /// A pane's new title tells the ⌘-click group its split is in, as one row (#1339), as the link's tab's does: a pane
    /// whose page is slow to load gets its title after the link's, and the group is named only once two tabs have theirs.
    /// A tab or a pane in no link group tells none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1339"))
    func aPanesTitleTellsItsSplitsGroup() {
        var today = SidebarItem.container(.today(spaceID: space))
        let loose = tab(today.id)
        var split = SidebarItem.split(parent: today.id)
        let left = tab(split.id)
        split.children = [left.id]
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        var inner = SidebarItem.split(parent: group.id)
        let q0 = tab(inner.id), q1 = tab(inner.id)
        inner.children = [q0.id, q1.id]
        let linked = tab(group.id)
        group.children = [inner.id, linked.id]
        var folder = SidebarItem.folder("Reading", parent: today.id)
        let inFolder = tab(folder.id)
        folder.children = [inFolder.id]
        today.children = [loose.id, split.id, group.id, folder.id]
        let item = lookup([today, loose, split, left, group, inner, q0, q1, linked, folder, inFolder])
        for pane in [q0.id, q1.id] {
            #expect(LinkGroupFolder.group(of: pane, item: item) == group.id, "a pane of the split in the group")
        }
        #expect(LinkGroupFolder.group(of: linked.id, item: item) == group.id, "the link's tab")
        for id in [loose.id, left.id, inFolder.id] {
            #expect(LinkGroupFolder.group(of: id, item: item) == nil, "a tab or a pane in no link group")
        }
    }

    /// A pinned tab's or a favorite's links (#999, brady-sewall; Dia 1.58.2): the first opens loose and waits, the second
    /// makes "Group N" in the first's place in Today with both; the pinned tab or favorite stays where it is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/999"))
    func aPinnedTabOrFavoritesSecondLinkGathersTheFirst() {
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var pinnedFolder = SidebarItem.folder("Video", parent: pinned.id)
        let inPinnedFolder = tab(pinnedFolder.id)
        pinnedFolder.children = [inPinnedFolder.id]
        let pinnedTab = tab(pinned.id)
        pinned.children = [pinnedTab.id, pinnedFolder.id]
        var favorites = SidebarItem.container(.favorites(spaceID: space))
        let favorite = tab(favorites.id)
        favorites.children = [favorite.id]
        var today = SidebarItem.container(.today(spaceID: space))
        let loose = tab(today.id), first = tab(today.id)
        var folder = SidebarItem.folder("Reading", parent: today.id)
        let filed = tab(folder.id)
        folder.children = [filed.id]
        today.children = [loose.id, first.id, folder.id]
        let item = lookup([pinned, pinnedFolder, inPinnedFolder, pinnedTab, favorites, favorite, today, loose, first, folder, filed])
        for id in [pinnedTab.id, inPinnedFolder.id, favorite.id] {
            #expect(LinkGroupFolder.waitsForASecondLink(source: id, item: item))
            #expect(LinkGroupFolder.plan(source: id, item: item, folderTitles: ["Group 1"], today: today.id, pending: nil) == .none,
                    "the first link opens loose")
            #expect(LinkGroupFolder.plan(source: id, item: item, folderTitles: ["Group 1"], today: today.id, pending: first.id)
                    == .gather(parent: today.id, index: 1, name: "Group 2", first: first.id), "the second gathers it")
        }
        #expect(LinkGroupFolder.plan(source: favorite.id, item: item, folderTitles: [], today: today.id, pending: filed.id) == .none,
                "a first link moved into a folder isn't gathered")
        #expect(LinkGroupFolder.plan(source: favorite.id, item: item, folderTitles: [], today: today.id, pending: UUID()) == .none,
                "nor one that closed")
        #expect(!LinkGroupFolder.waitsForASecondLink(source: loose.id, item: item), "a Today tab groups at once instead")
    }

    /// More links from the same pinned tab or favorite join the group its first link made.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/999"))
    func aPinnedTabsNextLinksJoinItsGroup() {
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        let source = tab(pinned.id), other = tab(pinned.id)
        pinned.children = [source.id, other.id]
        var today = SidebarItem.container(.today(spaceID: space))
        var group = SidebarItem.folder("Group 1", parent: today.id)
        group.linkGroup = true
        group.linkGroupSource = source.id
        let first = tab(group.id)
        group.children = [first.id]
        let loose = tab(today.id)
        today.children = [loose.id, group.id]
        let item = lookup([pinned, source, other, today, group, first, loose])
        #expect(LinkGroupFolder.plan(source: source.id, item: item, folderTitles: ["Group 1"], today: today.id, pending: nil)
                == .append(folder: group.id, index: 1))
        #expect(LinkGroupFolder.plan(source: other.id, item: item, folderTitles: ["Group 1"], today: today.id, pending: nil)
                == .none, "another pinned tab's link doesn't join it")
        #expect(LinkGroupFolder.plan(source: first.id, item: item, folderTitles: ["Group 1"], today: today.id, pending: nil)
                == .append(folder: group.id, index: 1), "a link from a tab in the group joins it too")
    }

    @Test func namesTakeTheLowestFreeNumber() {
        #expect(LinkGroupFolder.name(taken: []) == "Group 1")
        #expect(LinkGroupFolder.name(taken: ["Group 1", "Group 3"]) == "Group 2")
    }

    /// Down to one tab, a link group goes, a pinned tab's too (Dia 1.58.2); a plain folder never does.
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
        var pinnedLinks = group
        pinnedLinks.linkGroupSource = UUID()
        #expect(LinkGroupFolder.dissolves(pinnedLinks))
    }

    /// On cards a link group that gets a group inside it is the person's, as a renamed one is: it stays beside the group
    /// at one tab, and with the group alone. A tab or a split that comes in leaves it a link group, which goes at one tab.
    @Test func aGroupThatGetsAGroupInsideStays() {
        var links = SidebarItem.folder("Group 1", parent: nil)
        links.linkGroup = true
        links.linkGroupSource = UUID()
        links.children = [UUID(), UUID()]
        let inner = SidebarItem.folder("Group 2", parent: links.id)
        var kept = LinkGroupFolder.taking(inner, into: links)
        #expect(!kept.isLinkGroup && kept.linkGroupSource == nil)
        kept.children = [inner.id, links.children[0]]
        #expect(!LinkGroupFolder.dissolves(kept))
        kept.children = [inner.id]
        #expect(!LinkGroupFolder.dissolves(kept))

        for other in [tab(links.id), SidebarItem.split(parent: links.id)] {
            var still = LinkGroupFolder.taking(other, into: links)
            #expect(still == links)
            still.children = [other.id]
            #expect(LinkGroupFolder.dissolves(still))
        }
        let plain = SidebarItem.folder("Work", parent: nil)
        #expect(LinkGroupFolder.taking(inner, into: plain) == plain)
    }

    /// With every switch off too, a link group that gets a folder inside it, by New Folder Inside or a drag, is the
    /// person's: it stays beside the folder at one tab, and with the folder alone, where a link group would count the
    /// folder as a row and go while it still held it, leaving the folder in its place.
    @Test func aGroupThatGetsAFolderInsideStays() {
        var links = SidebarItem.folder("Group 1", parent: nil)
        links.linkGroup = true
        links.linkGroupSource = UUID()
        links.children = [UUID(), UUID()]
        let inner = SidebarItem.folder("New Folder", parent: links.id)
        var kept = LinkGroupFolder.taking(inner, into: links)
        #expect(!kept.isLinkGroup && kept.linkGroupSource == nil, "the person's folder from now on")
        kept.children = [inner.id, links.children[0]]
        #expect(!LinkGroupFolder.dissolves(kept), "it stays at one tab beside the folder")
        kept.children = [inner.id]
        #expect(!LinkGroupFolder.dissolves(kept), "and with the folder alone")
    }

    /// A name from Max ▸ Tidy Group Names is not a rename: the name is Cra's, the folder stays a link group, and it still
    /// goes at one tab. Only a name the person types makes it a plain folder (SidebarStore.rename), which stays.
    @Test func aNameFromTidyGroupNamesIsNoRename() {
        var group = SidebarItem.folder("Group 1", parent: nil)
        group.linkGroup = true
        group.children = [UUID()]
        group.title = "Lisbon Trip"
        #expect(LinkGroupFolder.dissolves(group), "named by Tidy Group Names, it goes at one tab")
        group.linkGroup = nil
        #expect(!LinkGroupFolder.dissolves(group), "renamed by the person, it stays")
    }
}
