import CraCore
import Foundation
import Testing

/// Settings ▸ Links ▸ "Open background tabs below the current tab" (GitHub #532): a link's tab goes
/// right below the tab it came from in Today, after the ones that tab opened before.
struct LinkTabPlacementTests {
    /// A small sidebar: Today with tabs, a folder and a split, Pinned with one tab, and Favorites.
    struct Sidebar {
        var items: [UUID: SidebarItem] = [:]
        let today: UUID, pinned: UUID, favorites: UUID
        /// Where a tab with no slot goes, as Settings ▸ Tabs ▸ "New tabs at the top" says: Today's top, or its end.
        var newTabsAtTop = false

        init() {
            let space = UUID()
            let t = SidebarItem.container(.today(spaceID: space)), p = SidebarItem.container(.pinned(spaceID: space))
            let f = SidebarItem.container(.favorites(spaceID: space))
            today = t.id
            pinned = p.id
            favorites = f.id
            items[t.id] = t
            items[p.id] = p
            items[f.id] = f
        }

        @discardableResult
        mutating func add(_ item: SidebarItem) -> UUID {
            items[item.id] = item
            if let p = item.parentID { items[p]!.children.append(item.id) }
            return item.id
        }

        @discardableResult
        mutating func tab(_ url: String, in parent: UUID, from referrer: UUID? = nil, created: Date? = nil) -> UUID {
            var t = SidebarItem.tab(url, parent: parent)
            if case .tab(var d) = t.data { d.referrerID = referrer; t.data = .tab(d) }
            if let created { t.createdAt = created }
            return add(t)
        }

        func slot(below source: UUID, afterEarlierLinks: Bool = true, today: UUID? = nil) -> LinkTabPlacement.Slot? {
            LinkTabPlacement.belowSource(source, afterEarlierLinks: afterEarlierLinks, today: today, newTabsAtTop: newTabsAtTop) {
                items[$0]
            }
        }

        /// Closes the tab `id`: it leaves its row.
        mutating func close(_ id: UUID) {
            let tab = items.removeValue(forKey: id)!
            items[tab.parentID!]!.children.removeAll { $0 == id }
        }

        /// A new tab (⌘T), where new tabs go in Today.
        @discardableResult
        mutating func newTab(_ url: String) -> UUID {
            let id = tab(url, in: today)
            if newTabsAtTop { items[today]!.children.removeLast(); items[today]!.children.insert(id, at: 0) }
            return id
        }

        /// A link's tab that `source` opens, as the app opens it: in the slot below `source`, else where new tabs go in
        /// Today, with `source` as its opener.
        @discardableResult
        mutating func open(_ url: String, from source: UUID) -> UUID {
            let slot = slot(below: source, today: today) ?? .init(parent: today, index: newTabsAtTop ? 0 : items[today]!.children.count)
            var t = SidebarItem.tab(url, parent: slot.parent)
            if case .tab(var d) = t.data { d.referrerID = source; t.data = .tab(d) }
            items[t.id] = t
            items[slot.parent]!.children.insert(t.id, at: slot.index)
            return t.id
        }

        /// The rows of `parent` by their tabs' addresses.
        func order(_ parent: UUID) -> [String] { items[parent]!.children.map { items[$0]?.tab?.url ?? "?" } }
    }

    /// On by default, as Arc places every link's tab: for new settings, for ones saved before the key existed, and for ones
    /// that saved it off while it was off by default (no mark), which turn it on once. A file saved after that keeps what
    /// it says, so a switch turned off stays off, and settings from another Mac never undo this Mac's mark.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/532"))
    func theSettingIsOnByDefault() throws {
        func load(_ json: String) throws -> AppSettings { try ModelFixtureTests.decoder.decode(AppSettings.self, from: Data(json.utf8)) }
        #expect(AppSettings().backgroundTabsBelowCurrent && AppSettings().backgroundTabsBelowCurrentDefaultMigrated)
        #expect(try load("{}").backgroundTabsBelowCurrent)
        #expect(try load(#"{"backgroundTabsBelowCurrent": false}"#).backgroundTabsBelowCurrent)
        var off = AppSettings()
        off.backgroundTabsBelowCurrent = false
        let saved = try ModelFixtureTests.decoder.decode(AppSettings.self, from: ModelFixtureTests.encoder.encode(off))
        #expect(!saved.backgroundTabsBelowCurrent)
        #expect(AppSettings().applyingSynced(saved).backgroundTabsBelowCurrentDefaultMigrated)
        #expect(UsageStats.reportedSettings.contains("backgroundTabsBelowCurrent"))
        #expect(UsageStats.unreportedSettings.contains("backgroundTabsBelowCurrentDefaultMigrated"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/532"))
    func aTodayTabsLinkGoesRightBelowIt() {
        var s = Sidebar()
        s.tab("https://a.com", in: s.today)
        let source = s.tab("https://b.com", in: s.today)
        s.tab("https://c.com", in: s.today)
        #expect(s.slot(below: source) == .init(parent: s.today, index: 2))
    }

    /// Three ⌘-clicks read top to bottom in the order they were clicked, and a tab the source didn't
    /// open ends the run.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/532"))
    func laterLinksGoAfterTheOnesTheSourceOpenedBefore() {
        var s = Sidebar()
        let source = s.tab("https://source.com", in: s.today)
        s.tab("https://one.com", in: s.today, from: source)
        s.tab("https://two.com", in: s.today, from: source)
        let other = s.tab("https://other.com", in: s.today)
        s.tab("https://three.com", in: s.today, from: source)
        #expect(s.slot(below: source) == .init(parent: s.today, index: 3))
        #expect(s.slot(below: source, afterEarlierLinks: false) == .init(parent: s.today, index: 1),
                "Open Link in New Tab, as before #532: straight under the source")
        #expect(s.slot(below: other) == .init(parent: s.today, index: 4))
    }

    /// A ⌘-clicks 1 and 2, 1 ⌘-clicks 1a and 1b, and A ⌘-clicks 3: Arc 1.177.0 and Dia 1.60.1 both read A, 1, 1a, 1b, 2,
    /// 3, one list per tab. A tab's links go after its whole list, the tabs it opened and the tabs those opened. Before,
    /// the run of tabs A opened itself stopped at 1a, so 3 went in above it.
    @Test func theSketchCaseReadsAsOneListPerTab() {
        var s = Sidebar()
        let a = s.tab("A", in: s.today)
        let one = s.open("1", from: a)
        s.open("2", from: a)
        s.open("1a", from: one)
        s.open("1b", from: one)
        s.open("3", from: a)
        #expect(s.order(s.today) == ["A", "1", "1a", "1b", "2", "3"])
    }

    /// A tab that no tab of the list opened ends the list: Arc keeps B below A's list.
    @Test func anUnrelatedTabEndsTheList() {
        var s = Sidebar()
        let a = s.tab("A", in: s.today)
        let one = s.tab("1", in: s.today, from: a)
        s.tab("1a", in: s.today, from: one)
        s.tab("1b", in: s.today, from: one)
        s.tab("2", in: s.today, from: a)
        s.tab("B", in: s.today)
        #expect(s.slot(below: a) == .init(parent: s.today, index: 5))
    }

    /// With the list's last tab, 2, closed, A's next link still goes after the list: Arc and Dia read A, 1, 1a, 1b, 3, 3.
    @Test func afterTheLastLinkClosedTheListStillLinesUp() {
        var s = Sidebar()
        let a = s.tab("A", in: s.today)
        let one = s.tab("1", in: s.today, from: a)
        s.tab("1a", in: s.today, from: one)
        s.tab("1b", in: s.today, from: one)
        s.tab("3", in: s.today, from: a)
        #expect(s.slot(below: a) == .init(parent: s.today, index: 5))
    }

    /// A tab the page opens in front (a target=_blank link, window.open, ⇧⌘-click) goes after the whole list too, with
    /// "Open background tabs below the current tab" off. Before, it went in after 1, above 1a.
    @Test func aTabInFrontGoesAfterTheWholeList() {
        var s = Sidebar()
        let a = s.tab("A", in: s.today)
        let one = s.tab("1", in: s.today, from: a)
        s.tab("1a", in: s.today, from: one)
        s.tab("1b", in: s.today, from: one)
        s.tab("2", in: s.today, from: a)
        s.tab("3", in: s.today, from: a)
        #expect(LinkTabPlacement.popupSlots(background: false, backgroundTabsBelowCurrent: false, standalone: false).first
                == .belowSource(afterEarlierLinks: true))
        #expect(s.slot(below: a) == .init(parent: s.today, index: 6))
    }

    /// A ⌘-clicks 1 and 2, 1 ⌘-clicks 1a and 1b, A ⌘-clicks 3, then 1 closes and A ⌘-clicks 3 again. Arc 1.177.0
    /// reads A, 3, 1a, 1b, 2, 3: once 1 is closed, 1a and 1b are no longer in A's list, so they end it and the new tab goes
    /// right below A. (Dia 1.60.1 puts it after the last 3.) Before, 1's copy in the Archive kept 1a and 1b in A's list.
    @Test func afterATabThatOpenedLinksClosesTheNextLinkGoesRightBelowItsOpener() {
        var s = Sidebar()
        let a = s.tab("A", in: s.today)
        let one = s.open("1", from: a)
        s.open("2", from: a)
        s.open("1a", from: one)
        s.open("1b", from: one)
        s.open("3", from: a)
        s.close(one)
        s.open("3*", from: a)
        #expect(s.order(s.today) == ["A", "3*", "1a", "1b", "2", "3"])
    }

    /// A split's panes share one list: a link from the right pane goes after the left pane's, below the split.
    @Test func aSplitsPanesShareOneList() {
        var s = Sidebar()
        let split = s.add(.split(parent: s.today))
        let left = s.tab("left", in: split), right = s.tab("right", in: split)
        let l1 = s.open("l1", from: left)
        let r1 = s.open("r1", from: right)
        #expect(s.items[s.today]!.children == [split, l1, r1])
    }

    /// A pinned tab's links open in Today: the first where new tabs go, and each later one after the list of the newest
    /// row it opened there, as a Today tab's do. Arc 1.177.0 reads 1, 1a, 1b, 2, 3 in Today for a pinned A, and for one in
    /// a pinned folder; a favorite is inferred to follow it. Before, each of their links went where new tabs go.
    @Test func aPinnedTabsLinksLineUpInToday() {
        for container in [\Sidebar.pinned, \Sidebar.favorites] {
            var s = Sidebar()
            let p = s.tab("P", in: s[keyPath: container])
            #expect(s.slot(below: p, today: s.today) == nil, "the first link goes where new tabs go")
            let one = s.open("1", from: p)
            s.open("2", from: p)
            s.open("1a", from: one)
            s.open("1b", from: one)
            s.open("3", from: p)
            #expect(s.order(s.today) == ["1", "1a", "1b", "2", "3"])
        }
    }

    /// A pinned tab that stays open for days, a mail tab say, keeps older lists in Today. Its next link goes after the
    /// newest row it opened there, by when that row was made: with new tabs at the top (n1 above the old list o1, o2)
    /// and at the bottom (n1 below it), so a new session's links don't join an old list. Rows made in the same second,
    /// as they read after a relaunch, go by their place: the lower one is the newer.
    @Test func aPinnedTabsLinksFollowItsNewestListInToday() {
        let early = Date(timeIntervalSince1970: 1_800_000_000), late = early.addingTimeInterval(3_600)
        var on = Sidebar()
        on.newTabsAtTop = true
        let p = on.tab("P", in: on.pinned)
        on.tab("n1", in: on.today, from: p, created: late)
        on.tab("X", in: on.today, created: late)
        on.tab("o1", in: on.today, from: p, created: early)
        on.tab("o2", in: on.today, from: p, created: early)
        #expect(on.slot(below: p, today: on.today) == .init(parent: on.today, index: 1))

        var off = Sidebar()
        let q = off.tab("P", in: off.pinned)
        off.tab("o1", in: off.today, from: q, created: early)
        off.tab("o2", in: off.today, from: q, created: early)
        off.tab("X", in: off.today, created: late)
        off.tab("n1", in: off.today, from: q, created: late)
        #expect(off.slot(below: q, today: off.today) == .init(parent: off.today, index: 4))

        var tie = Sidebar()
        let r = tie.tab("P", in: tie.pinned)
        tie.tab("a", in: tie.today, from: r, created: early)
        tie.tab("Y", in: tie.today, created: early)
        tie.tab("b", in: tie.today, from: r, created: early)
        #expect(tie.slot(below: r, today: tie.today) == .init(parent: tie.today, index: 3))
    }

    /// A pinned tab's or a favorite's next link lines up after its list only while that list is still where new tabs go.
    /// Arc 1.177.0, 14 Dec 2026: A, pinned and then a favorite, ⌘-clicks 1, the new tabs X, Y and Z open above 1, and A
    /// ⌘-clicks 2: Today reads 2, Z, Y, X, 1. With nothing newer above 1 it reads 1, 2, B (11 Dec 2026). Before, 2 went
    /// after 1, below the newer tabs: Z, Y, X, 1, 2. Arc always puts new tabs at the top; with them at the bottom the
    /// rule holds at that end, so Today reads 1, X, Y, Z, 2 and B, 1, 2.
    @Test func aPinnedTabsLinksLineUpOnlyWhileTheirListIsWhereNewTabsGo() {
        for container in [\Sidebar.pinned, \Sidebar.favorites] {
            for atTop in [true, false] {
                let place = atTop ? "new tabs at the top" : "new tabs at the bottom"
                var sunk = Sidebar()
                sunk.newTabsAtTop = atTop
                let a = sunk.tab("A", in: sunk[keyPath: container])
                sunk.open("1", from: a)
                for name in ["X", "Y", "Z"] { sunk.newTab(name) }
                sunk.open("2", from: a)
                #expect(sunk.order(sunk.today) == (atTop ? ["2", "Z", "Y", "X", "1"] : ["1", "X", "Y", "Z", "2"]), "\(place)")

                var fresh = Sidebar()
                fresh.newTabsAtTop = atTop
                fresh.newTab("B")
                let b = fresh.tab("A", in: fresh[keyPath: container])
                fresh.open("1", from: b)
                fresh.open("2", from: b)
                #expect(fresh.order(fresh.today) == (atTop ? ["1", "2", "B"] : ["B", "1", "2"]), "\(place)")
            }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/532"))
    func aTabInAFolderGetsItsSlotInTheFolder() {
        var s = Sidebar()
        s.tab("https://a.com", in: s.today)
        let folder = s.add(.folder("Work", parent: s.today))
        s.tab("https://x.com", in: folder)
        let source = s.tab("https://y.com", in: folder)
        #expect(s.slot(below: source) == .init(parent: folder, index: 2))
    }

    /// A pane's link never becomes a pane: it goes below the split in Today. Before, "Open Link in New
    /// Tab" from a pane put the tab into the split.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/532"))
    func aSplitPanesLinkGoesBelowTheSplit() {
        var s = Sidebar()
        s.tab("https://a.com", in: s.today)
        let split = s.add(.split(parent: s.today))
        s.tab("https://left.com", in: split)
        let pane = s.tab("https://right.com", in: split)
        s.tab("https://c.com", in: s.today)
        #expect(s.slot(below: pane) == .init(parent: s.today, index: 2))
        #expect(s.slot(below: pane, afterEarlierLinks: false) == .init(parent: s.today, index: 2))
    }

    /// Discord (EPIC Cy, 1 Dec 2026): after Tidy Tabs, a link ⌘-clicked in a grouped tab went to the top of Today,
    /// out of the group. With "Open background tabs below the current tab" off it now goes where new tabs go inside
    /// the group: its top, or its end with new tabs at the bottom. A split in the group counts as its pane's place.
    @Test func aLinkFromATidyGroupStaysInTheGroup() {
        var s = Sidebar()
        s.tab("https://loose.com", in: s.today)
        let group = s.add(.tabGroup("Planets", parent: s.today))
        s.tab("https://mars.com", in: group)
        let source = s.tab("https://venus.com", in: group)
        let split = s.add(.split(parent: group))
        let pane = s.tab("https://pane.com", in: split)
        func slot(_ tab: UUID, atTop: Bool) -> LinkTabPlacement.Slot? {
            LinkTabPlacement.inTabGroup(of: tab, atTop: atTop) { s.items[$0] }
        }
        #expect(slot(source, atTop: true) == .init(parent: group, index: 0))
        #expect(slot(source, atTop: false) == .init(parent: group, index: 3))
        #expect(slot(pane, atTop: true) == .init(parent: group, index: 0))
    }

    /// Only a Tidy group keeps its links: a loose Today tab's, a folder's, a pinned tab's links go where new tabs go.
    @Test func outsideATidyGroupThereIsNoGroupSlot() {
        var s = Sidebar()
        let loose = s.tab("https://loose.com", in: s.today)
        let folder = s.add(.folder("Work", parent: s.today))
        let inFolder = s.tab("https://x.com", in: folder)
        let pinnedGroup = s.add(.tabGroup("Odd", parent: s.pinned))
        let pinnedTab = s.tab("https://pinned.com", in: pinnedGroup)
        for tab in [loose, inFolder, pinnedTab, UUID()] {
            #expect(LinkTabPlacement.inTabGroup(of: tab, atTop: true) { s.items[$0] } == nil)
        }
    }

    /// Today with Trip, a person's group, holding Museums, a group in it; a ⌘-click group; a Tidy Tabs group; Pinned
    /// with a group in a group; a live folder; a loose tab and a loose split.
    struct Groups {
        var s = Sidebar()
        let loose: UUID, loosePane: UUID, alpha: UUID, trip: UUID, museums: UUID, louvre: UUID, museumsPane: UUID
        let links: UUID, linked: UUID, tidy: UUID, venus: UUID, pinnedTab: UUID, pinnedInner: UUID, fed: UUID

        init() {
            loose = s.tab("https://loose.com", in: s.today)
            let looseSplit = s.add(.split(parent: s.today))
            loosePane = s.tab("https://left.com", in: looseSplit)
            trip = s.add(.folder("Trip", parent: s.today))
            alpha = s.tab("https://alpha.com", in: trip)
            museums = s.add(.folder("Museums", parent: trip))
            louvre = s.tab("https://louvre.com", in: museums)
            let split = s.add(.split(parent: museums))
            museumsPane = s.tab("https://prado.com", in: split)
            s.tab("https://orsay.com", in: museums)
            s.tab("https://beta.com", in: trip)
            var group = SidebarItem.folder("Group 1", parent: s.today)
            group.linkGroup = true
            links = s.add(group)
            linked = s.tab("https://news.com", in: links)
            s.tab("https://news.com/story", in: links)
            tidy = s.add(.tabGroup("Planets", parent: s.today))
            s.tab("https://mars.com", in: tidy)
            venus = s.tab("https://venus.com", in: tidy)
            let pinnedGroup = s.add(.folder("Work", parent: s.pinned))
            pinnedTab = s.tab("https://work.com", in: pinnedGroup)
            let pinnedInnerGroup = s.add(.folder("Docs", parent: pinnedGroup))
            pinnedInner = s.tab("https://docs.com", in: pinnedInnerGroup)
            var live = SidebarItem.folder("PRs", parent: s.today)
            live.liveFolder = LiveFolderData()
            let liveID = s.add(live)
            fed = s.tab("https://github.com/pr/1", in: liveID)
        }

        func slot(_ tab: UUID, atTop: Bool = true, cards: Bool) -> LinkTabPlacement.Slot? {
            LinkTabPlacement.inGroup(of: tab, atTop: atTop, cards: cards) { s.items[$0] }
        }
    }

    /// With "Open folders on cards" on, a link from a tab in a group in Today opens in that group, as in Dia (2 Dec
    /// 2026): a person's group, one in it, a ⌘-click group and a Tidy Tabs group alike. Off, only a Tidy Tabs group kept
    /// the link; from the others it went to the top of Today, so on cards two groups that look alike placed it apart. A
    /// split in a group counts as its pane's place.
    @Test func onCardsALinkFromAGroupGoesIntoTheGroup() {
        let g = Groups()
        #expect(g.slot(g.louvre, atTop: false, cards: true) == .init(parent: g.museums, index: 3), "a group in a group: its own end")
        #expect(g.slot(g.museumsPane, atTop: false, cards: true) == .init(parent: g.museums, index: 3))
        #expect(g.slot(g.alpha, atTop: false, cards: true) == .init(parent: g.trip, index: 3), "a person's group: after Museums")
        #expect(g.slot(g.linked, atTop: false, cards: true) == .init(parent: g.links, index: 2))
        #expect(g.slot(g.venus, atTop: false, cards: true) == .init(parent: g.tidy, index: 2))
        // "Group links you ⌘-click" makes no group in a group: a tab in a person's group or a Tidy Tabs group gets no
        // plan, and one in a ⌘-click group joins its end.
        func plan(_ tab: UUID) -> LinkGroupFolder.Plan {
            LinkGroupFolder.plan(source: tab, item: { g.s.items[$0] }, folderTitles: [], today: g.s.today, pending: nil)
        }
        #expect(plan(g.louvre) == .none && plan(g.alpha) == .none && plan(g.venus) == .none)
        #expect(plan(g.linked) == .append(folder: g.links, index: 1), "after linked's list, which the story it didn't open ends")
    }

    /// On cards the link goes where new tabs go in its group, as Settings ▸ Tabs ▸ "New tabs at the top" says (Victor, 5
    /// Dec 2026, on PR #1223): the group's top with it on, before the tab it came from, its end with it off, as a Tidy
    /// Tabs group already placed it (`inTabGroup`). The PR placed it at the end either way.
    @Test func onCardsALinkFollowsNewTabsAtTheTop() {
        let g = Groups()
        for (tab, group) in [(g.louvre, g.museums), (g.museumsPane, g.museums), (g.alpha, g.trip), (g.linked, g.links), (g.venus, g.tidy)] {
            #expect(g.slot(tab, atTop: true, cards: true) == .init(parent: group, index: 0))
        }
        #expect(g.slot(g.louvre, atTop: false, cards: true) == .init(parent: g.museums, index: 3))
        // Cards on or off, a Tidy Tabs group places it the same.
        for atTop in [true, false] {
            #expect(g.slot(g.venus, atTop: atTop, cards: true) == g.slot(g.venus, atTop: atTop, cards: false))
        }
    }

    /// On cards a loose tab, a loose split's pane, a pinned group's tab (#999 keeps its rule), a live folder's, a folder
    /// and a gone tab have no group slot: their links go where they went.
    @Test func onCardsOnlyAGroupInTodayHasASlot() {
        let g = Groups()
        for tab in [g.loose, g.loosePane, g.pinnedTab, g.pinnedInner, g.fed, g.trip, UUID()] {
            #expect(g.slot(tab, cards: true) == nil)
        }
    }

    /// With cards off, as before: a Tidy Tabs group keeps a link where new tabs go in it (`inTabGroup`), and every other
    /// group has no slot.
    @Test func withCardsOffOnlyATidyGroupHasASlot() {
        let g = Groups()
        #expect(g.slot(g.venus, atTop: true, cards: false) == .init(parent: g.tidy, index: 0))
        #expect(g.slot(g.venus, atTop: false, cards: false) == .init(parent: g.tidy, index: 2))
        for tab in [g.louvre, g.museumsPane, g.alpha, g.linked, g.loose, g.pinnedTab, g.fed] {
            #expect(g.slot(tab, cards: false) == nil)
        }
    }

    /// Live folders keep no slot, and nor do pinned tabs and favorites outside Today: their links open where new tabs go.
    /// Given the space's Today, a pinned tab's later links line up there after its list (#532 kept every one of them with
    /// the new tabs; Arc 1.177.0 lines them up), and Open Link in New Tab, straight under the source, still has no slot.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/532"))
    func outsideTodayThereIsNoSlot() {
        var s = Sidebar()
        let pinnedTab = s.tab("https://pinned.com", in: s.pinned)
        #expect(s.slot(below: pinnedTab) == nil)
        var live = SidebarItem.folder("PRs", parent: s.today)
        live.liveFolder = LiveFolderData()
        let liveID = s.add(live)
        let fed = s.tab("https://github.com/pr/1", in: liveID)
        #expect(s.slot(below: fed) == nil)
        #expect(s.slot(below: UUID()) == nil, "a source tab that's gone")
        #expect(s.slot(below: s.today) == nil, "only a tab is a source")
        s.tab("https://one.com", in: s.today, from: pinnedTab)
        #expect(s.slot(below: pinnedTab, today: s.today) == .init(parent: s.today, index: 2), "after the link it opened in Today")
        #expect(s.slot(below: pinnedTab, afterEarlierLinks: false, today: s.today) == nil)
    }

    /// A page's new tab Chromium makes in front of it (a plain click on a target=_blank link, window.open from a click,
    /// ⇧⌘-click) goes right below the tab it came from, after the tabs that tab opened before, whatever the background
    /// setting, as Arc 1.175 puts every tab a page opens (measured 3 Dec 2026; #1106: PeopleSoft's "New Window" went to
    /// the top of Today). Behind the page (⌘-click, middle click) it keeps
    /// its rules: the ⌘-click group first, below the source only with the setting on (#532), else the source's Tidy
    /// Tabs group, else where new tabs go.
    /// Arc puts a page's ⌘-clicked tabs right below it in Today, in the order clicked (GitHub #1607's recording, as
    /// tonibiocic measured on Arc 1.176.0). Cra does that with Settings ▸ Links ▸ "Open background tabs below the current
    /// tab" on, which is on by default since Victor chose Arc's order on 14 Dec 2026 (PR #1506; off from 30 Nov until then);
    /// tabs a page opens in front go below it either way (#1106).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1607"))
    func withTheSettingOnCommandClickedTabsLineUpBelowTheirPage() {
        typealias P = LinkTabPlacement
        #expect(AppSettings().backgroundTabsBelowCurrent)
        #expect(P.popupSlots(background: true, backgroundTabsBelowCurrent: true, standalone: true)
                == [.belowSource(afterEarlierLinks: true)])
        #expect(P.popupSlots(background: false, backgroundTabsBelowCurrent: false, standalone: true)
                == [.belowSource(afterEarlierLinks: true)])
        // Letitia Wright's page between Black Panther and Lupita Nyong'o: its first ⌘-click goes right below it, the
        // next after that one, and Lupita Nyong'o stays below them all.
        var s = Sidebar()
        s.tab("https://imdb.com/black-panther", in: s.today)
        let page = s.tab("https://imdb.com/letitia-wright", in: s.today)
        s.tab("https://imdb.com/lupita-nyongo", in: s.today)
        #expect(s.slot(below: page) == .init(parent: s.today, index: 2))
        s.items[s.today]!.children.insert(s.tab("https://imdb.com/title/black-panther", in: s.today, from: page), at: 2)
        s.items[s.today]!.children.removeLast()
        #expect(s.slot(below: page) == .init(parent: s.today, index: 3))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1106"))
    func aForegroundPopupTabGoesBelowItsSource() {
        typealias P = LinkTabPlacement
        for setting in [false, true] {
            for standalone in [false, true] {
                #expect(P.popupSlots(background: false, backgroundTabsBelowCurrent: setting, standalone: standalone)
                        == [.belowSource(afterEarlierLinks: true)] + (standalone ? [] : [.sourcesTabGroup]))
            }
        }
        #expect(P.popupSlots(background: true, backgroundTabsBelowCurrent: false, standalone: false)
                == [.linkGroup, .sourcesTabGroup])
        #expect(P.popupSlots(background: true, backgroundTabsBelowCurrent: true, standalone: false)
                == [.linkGroup, .belowSource(afterEarlierLinks: true), .sourcesTabGroup])
        #expect(P.popupSlots(background: true, backgroundTabsBelowCurrent: true, standalone: true)
                == [.belowSource(afterEarlierLinks: true)])
        #expect(P.popupSlots(background: true, backgroundTabsBelowCurrent: false, standalone: true) == [])
    }

    /// A link that a page on Safari's engine opens in a new tab tries the slots a Chromium page's new tab tries, so it lands
    /// where a Chromium page puts it. From Louvre in Museums with "Open folders on cards" on, a ⌘-click goes to Museums' top
    /// with new tabs at the top and to its end with them at the bottom (PR #1223 left Safari's engine out); from a loose
    /// tab it goes where new tabs go, or right below it with "Open background tabs below the current tab" on. Before, it went
    /// right below its source, as the page menu's Open Link in New Tab, which keeps its order.
    @Test func aLinkOnSafarisEngineGoesWhereAChromiumPagePutsIt() {
        typealias P = LinkTabPlacement
        let g = Groups()
        // The first of `kinds` that gives `source` a slot, asked in order as BrowserManager asks them, with cards on and
        // "Group links you ⌘-click" off.
        func place(_ kinds: [P.PopupSlot], from source: UUID, atTop: Bool = true) -> P.Slot? {
            for kind in kinds {
                let slot: P.Slot?
                switch kind {
                case .linkGroup: slot = nil
                case .belowSource(let afterEarlierLinks): slot = P.belowSource(source, afterEarlierLinks: afterEarlierLinks) { g.s.items[$0] }
                case .sourcesTabGroup: slot = P.inGroup(of: source, atTop: atTop, cards: true) { g.s.items[$0] }
                case .pinnedFolder: slot = P.inPinnedFolder(of: source) { g.s.items[$0] }
                }
                if let slot { return slot }
            }
            return nil
        }
        func safari(background: Bool, belowCurrent: Bool = false) -> [P.PopupSlot] {
            P.linkTabSlots(pagesNewTab: true, background: background, backgroundTabsBelowCurrent: belowCurrent, standalone: false)
        }
        #expect(place(safari(background: true), from: g.louvre) == .init(parent: g.museums, index: 0), "⌘-click: Museums' top")
        #expect(place(safari(background: true), from: g.louvre, atTop: false) == .init(parent: g.museums, index: 3), "its end")
        #expect(place(safari(background: true), from: g.museumsPane) == .init(parent: g.museums, index: 0), "a pane of a split in it")
        #expect(place(safari(background: true), from: g.venus) == .init(parent: g.tidy, index: 0))
        #expect(place(safari(background: true), from: g.loose) == nil, "from a loose tab: where new tabs go")
        #expect(place(safari(background: true, belowCurrent: true), from: g.loose) == .init(parent: g.s.today, index: 1))
        #expect(place(safari(background: false), from: g.louvre) == .init(parent: g.museums, index: 1), "⇧⌘-click: right below")
        for background in [false, true] {
            for belowCurrent in [false, true] {
                for standalone in [false, true] {
                    #expect(P.linkTabSlots(pagesNewTab: true, background: background, backgroundTabsBelowCurrent: belowCurrent,
                                           standalone: standalone)
                            == P.popupSlots(background: background, backgroundTabsBelowCurrent: belowCurrent, standalone: standalone))
                }
            }
        }
        // The page menu's Open Link in New Tab, a Peek's link and a blocked pop-up: the ⌘-click group behind the page, then
        // right below the source.
        #expect(P.linkTabSlots(pagesNewTab: false, background: true, backgroundTabsBelowCurrent: false, standalone: false)
                == [.linkGroup, .belowSource(afterEarlierLinks: false)])
        #expect(P.linkTabSlots(pagesNewTab: false, background: true, backgroundTabsBelowCurrent: true, standalone: false)
                == [.linkGroup, .belowSource(afterEarlierLinks: true)])
        #expect(P.linkTabSlots(pagesNewTab: false, background: true, backgroundTabsBelowCurrent: false, standalone: true)
                == [.belowSource(afterEarlierLinks: false)])
        #expect(P.linkTabSlots(pagesNewTab: false, background: false, backgroundTabsBelowCurrent: true, standalone: false)
                == [.belowSource(afterEarlierLinks: true)], "in front of the page too, as a page's own new tab in front")
        #expect(P.linkTabSlots(pagesNewTab: false, background: false, backgroundTabsBelowCurrent: false, standalone: false,
                               afterEarlierLinks: true) == [.belowSource(afterEarlierLinks: true)])
        #expect(place(P.linkTabSlots(pagesNewTab: false, background: true, backgroundTabsBelowCurrent: false, standalone: false),
                      from: g.louvre) == .init(parent: g.museums, index: 1))
    }

    /// Settings ▸ Links ▸ "Keep links in pinned folders" (Cra's own): a link from a tab in a folder in Pinned opens in that
    /// folder right below its source, after the tabs the source opened before, so A's links read A, 1, 2 as in Today and
    /// as Chrome and Firefox line up a tab's links. A folder in a folder keeps it in the inner one, and a split's pane
    /// below its split. The first build put it at the folder's top with "New tabs at the top" on, above its source.
    @Test func aLinkFromAPinnedFolderOpensBelowItsSource() {
        var g = Groups()
        let work = g.s.items[g.pinnedTab]!.parentID!, docs = g.s.items[g.pinnedInner]!.parentID!
        let split = g.s.add(.split(parent: work))
        let pane = g.s.tab("https://pane.com", in: split)
        func slot(_ tab: UUID) -> LinkTabPlacement.Slot? {
            LinkTabPlacement.inPinnedFolder(of: tab) { [s = g.s] in s.items[$0] }
        }
        #expect(slot(g.pinnedTab) == .init(parent: work, index: 1), "right below work.com, before Docs")
        #expect(slot(g.pinnedInner) == .init(parent: docs, index: 1))
        #expect(slot(pane) == .init(parent: work, index: 3), "below the split, never in it")

        // work.com opens 1, then 2: each goes after the one before it, so they read in the order they were clicked.
        let first = g.s.tab("https://one.com", in: work, from: g.pinnedTab)
        g.s.items[work]!.children.removeLast()
        g.s.items[work]!.children.insert(first, at: 1)
        #expect(slot(g.pinnedTab) == .init(parent: work, index: 2), "after 1, its earlier link")
    }

    /// Only a folder in Pinned keeps its links: a loose pinned tab, a favorite in a folder, a tab in a live folder in
    /// Pinned, a tab in a Today folder and a gone tab have no slot, and their links go where they went.
    @Test func onlyAPinnedFolderKeepsItsLinks() {
        var g = Groups()
        let loosePinned = g.s.tab("https://mail.com", in: g.s.pinned)
        let favoriteFolder = g.s.add(.folder("Faves", parent: g.s.favorites))
        let favorite = g.s.tab("https://fave.com", in: favoriteFolder)
        var live = SidebarItem.folder("Issues", parent: g.s.pinned)
        live.liveFolder = LiveFolderData()
        let liveID = g.s.add(live)
        let issue = g.s.tab("https://github.com/issue/1", in: liveID)
        let s = g.s
        for tab in [loosePinned, favorite, issue, g.alpha, g.louvre, g.venus, g.loose, UUID()] {
            #expect(LinkTabPlacement.inPinnedFolder(of: tab) { s.items[$0] } == nil)
        }
    }

    /// With the switch on the pinned folder is tried first, before the ⌘-click group and the slot below the source, for a
    /// page's new tab and for a link Cra opens itself; never in an Incognito or Blank Window, which has no Pinned.
    @Test func thePinnedFolderIsTriedFirst() {
        typealias P = LinkTabPlacement
        for background in [true, false] {
            for below in [true, false] {
                let pages = P.popupSlots(background: background, backgroundTabsBelowCurrent: below, standalone: false, pinnedFolderLinks: true)
                #expect(pages == [.pinnedFolder] + P.popupSlots(background: background, backgroundTabsBelowCurrent: below, standalone: false))
                let own = P.linkTabSlots(pagesNewTab: false, background: background, backgroundTabsBelowCurrent: below, standalone: false,
                                         pinnedFolderLinks: true)
                #expect(own == [.pinnedFolder] + P.linkTabSlots(pagesNewTab: false, background: background,
                                                                 backgroundTabsBelowCurrent: below, standalone: false))
                #expect(P.popupSlots(background: background, backgroundTabsBelowCurrent: below, standalone: true, pinnedFolderLinks: true)
                        .contains(.pinnedFolder) == false)
                #expect(P.linkTabSlots(pagesNewTab: true, background: background, backgroundTabsBelowCurrent: below, standalone: false,
                                       pinnedFolderLinks: true).first == .pinnedFolder)
            }
        }
    }

    /// The switch starts off, an older settings file reads it off, it survives a save, and it is reported like every other.
    @Test func keepLinksInPinnedFoldersStartsOffAndIsReported() throws {
        #expect(!AppSettings().linksStayInPinnedFolders)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))).linksStayInPinnedFolders)
        var on = AppSettings()
        on.linksStayInPinnedFolders = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).linksStayInPinnedFolders)
        #expect(UsageStats.reportedSettings.contains("linksStayInPinnedFolders"))
        #expect(UsageStats.changedSettings(on)["linksStayInPinnedFolders"] == "true")
    }
}
