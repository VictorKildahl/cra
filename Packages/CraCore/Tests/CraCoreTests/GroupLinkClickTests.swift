import CraCore
import Foundation
import Testing

/// Settings ▸ Links ▸ "⌥⇧-click opens tab in group" (Cra's own, after Dia): which ⌥⇧-clicked links open as a tab
/// in the source tab's group instead of a Peek, and where: its top or its end, as "New tabs at the top" says. The keys are the click's own.
struct GroupLinkClickTests {
    static let option = KeyChord.Modifiers.option.rawValue
    static let command = KeyChord.Modifiers.command.rawValue
    static let shift = KeyChord.Modifiers.shift.rawValue
    static let control = KeyChord.Modifiers.control.rawValue
    /// Caps Lock (NSEvent.ModifierFlags.capsLock) and Fn (.function).
    static let capsLock: UInt = 1 << 16
    static let function: UInt = 1 << 23
    static let link = "https://example.com/a"

    let space = UUID()

    func tab(_ parent: UUID) -> SidebarItem { SidebarItem.tab("https://example.com", title: "t", parent: parent) }

    func lookup(_ all: [SidebarItem]) -> (UUID) -> SidebarItem? {
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return { byID[$0] }
    }

    /// Today › Reading (a page and one more tab), a loose tab beside it.
    struct TodayGroup {
        var today: SidebarItem, reading: SidebarItem, page: SidebarItem, other: SidebarItem, loose: SidebarItem
        var items: [SidebarItem] { [today, reading, page, other, loose] }
    }

    func todayGroup() -> TodayGroup {
        var today = SidebarItem.container(.today(spaceID: space))
        var reading = SidebarItem.folder("Reading", parent: today.id)
        let page = tab(reading.id), other = tab(reading.id), loose = tab(today.id)
        reading.children = [page.id, other.id]
        today.children = [reading.id, loose.id]
        return TodayGroup(today: today, reading: reading, page: page, other: other, loose: loose)
    }

    func slot(_ g: TodayGroup, from source: UUID? = nil, url: String = link, keys: UInt = option | shift,
              age: TimeInterval = 0.05, enabled: Bool = true, atTop: Bool = false) -> LinkTabPlacement.Slot? {
        GroupLinkClick.slot(url, from: source ?? g.page.id, clickModifiers: keys, clickAge: age, enabled: enabled, atTop: atTop,
                            item: lookup(g.items))
    }

    /// The switch on, the page in a group and new tabs at the bottom: the link's tab goes to the group's end, after the
    /// tabs already in it.
    @Test func aLinkOptionShiftClickedInAGroupOpensAtItsEnd() {
        let g = todayGroup()
        #expect(slot(g) == LinkTabPlacement.Slot(parent: g.reading.id, index: 2))
        #expect(slot(g, from: g.other.id) == LinkTabPlacement.Slot(parent: g.reading.id, index: 2))
        // Caps Lock or Fn held as well still is a ⌥⇧-click.
        #expect(slot(g, keys: Self.option | Self.shift | Self.capsLock | Self.function) == LinkTabPlacement.Slot(parent: g.reading.id, index: 2))
    }

    /// With Settings ▸ Tabs ▸ "New tabs at the top" on, the link's tab goes to the group's top, before the tab it came
    /// from, as new tabs go (Victor, 5 Dec 2026, on PR #1223). The PR placed it at the end either way.
    @Test func withNewTabsAtTheTopItOpensAtTheGroupsTop() {
        let g = todayGroup()
        #expect(slot(g, atTop: true) == LinkTabPlacement.Slot(parent: g.reading.id, index: 0))
        #expect(slot(g, from: g.other.id, atTop: true) == LinkTabPlacement.Slot(parent: g.reading.id, index: 0))
        #expect(slot(g, from: g.loose.id, atTop: true) == nil, "still no group for a loose tab")
    }

    /// The switch off: a ⌥⇧-click stays a Shift-click, a Peek, as before.
    @Test func withTheSwitchOffTheClickStaysAShiftClick() {
        let g = todayGroup()
        #expect(slot(g, enabled: false) == nil)
    }

    /// From a tab in no group the click stays a Shift-click: there is no group for the tab to join, so the click does what
    /// it did before the switch, a Peek.
    @Test func fromATabInNoGroupTheClickStaysAShiftClick() {
        let g = todayGroup()
        #expect(slot(g, from: g.loose.id) == nil)
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        let pinnedTab = tab(pinned.id)
        pinned.children = [pinnedTab.id]
        var favorites = SidebarItem.container(.favorites(spaceID: space))
        let favorite = tab(favorites.id)
        favorites.children = [favorite.id]
        let item = lookup([pinned, pinnedTab, favorites, favorite])
        for id in [pinnedTab.id, favorite.id] {
            #expect(GroupLinkClick.slot(Self.link, from: id, clickModifiers: Self.option | Self.shift, clickAge: 0.05, enabled: true,
                                        atTop: false, item: item) == nil)
        }
    }

    /// ⇧ alone is always a Peek, and the other keys stay their own clicks, even with ⌥⇧ held by the time the engine asks.
    @Test func onlyTheClicksOwnOptionShiftCounts() {
        let g = todayGroup()
        #expect(slot(g, keys: Self.shift) == nil, "⇧ alone is a Peek everywhere")
        #expect(slot(g, keys: 0) == nil)
        #expect(slot(g, keys: Self.option) == nil, "Split View")
        #expect(slot(g, keys: Self.option | Self.command) == nil, "Split View, or a Little Window")
        #expect(slot(g, keys: Self.option | Self.shift | Self.command) == nil)
        #expect(slot(g, keys: Self.option | Self.shift | Self.control) == nil, "a right-click")
    }

    @Test func onlyAClickInThisPageJustNowCounts() {
        let g = todayGroup()
        #expect(slot(g, age: LinkSplitClick.freshness) != nil)
        #expect(slot(g, age: LinkSplitClick.freshness + 0.01) == nil, "a page's own window.open long after the click")
        #expect(slot(g, age: -1) == nil, "the last click was in another page or window")
    }

    @Test func onlyPagesATabCanShowOpenOne() {
        let g = todayGroup()
        for url in ["file:///tmp/a.html", "cra://settings", "spotify:track:1", "mailto:someone@example.com", ""] {
            #expect(slot(g, url: url) == nil, "\(url)")
        }
    }

    /// Every kind of group counts, pinned ones too and at any depth: the innermost group the page is in gets the tab. A
    /// split's pane opens it at the end of the split's group.
    @Test func everyKindOfGroupCounts() {
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var work = SidebarItem.folder("Work", parent: pinned.id)
        var deep = SidebarItem.folder("Deep", parent: work.id)
        let pinnedPage = tab(work.id), deepPage = tab(deep.id)
        deep.children = [deepPage.id]
        work.children = [pinnedPage.id, deep.id]
        pinned.children = [work.id]
        var today = SidebarItem.container(.today(spaceID: space))
        var linkGroup = SidebarItem.folder("Group 1", parent: today.id)
        linkGroup.linkGroup = true
        var tidy = SidebarItem.folder("News", parent: today.id)
        tidy.tabGroup = true
        let linked = tab(linkGroup.id), tidied = tab(tidy.id)
        linkGroup.children = [linked.id]
        tidy.children = [tidied.id]
        var split = SidebarItem.split(parent: work.id)
        let pane = tab(split.id), pane2 = tab(split.id)
        split.children = [pane.id, pane2.id]
        work.children.append(split.id)
        today.children = [linkGroup.id, tidy.id]
        let item = lookup([pinned, work, deep, pinnedPage, deepPage, today, linkGroup, tidy, linked, tidied, split, pane, pane2])
        let cases: [(UUID, LinkTabPlacement.Slot)] = [
            (pinnedPage.id, .init(parent: work.id, index: 3)),
            (deepPage.id, .init(parent: deep.id, index: 1)),
            (linked.id, .init(parent: linkGroup.id, index: 1)),
            (tidied.id, .init(parent: tidy.id, index: 1)),
            (pane2.id, .init(parent: work.id, index: 3)),
        ]
        for (source, end) in cases {
            #expect(GroupLinkClick.slot(Self.link, from: source, clickModifiers: Self.option | Self.shift, clickAge: 0.05, enabled: true,
                                        atTop: false, item: item) == end)
        }
    }

    /// A live folder fills itself and takes nothing dropped into it, and a folder of favorites isn't a sidebar group: a
    /// ⌥⇧-click from their tabs stays a Shift-click. A split loose in Today is no group either.
    @Test func liveFoldersFavoritesFoldersAndLooseSplitsAreNoGroup() {
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        var live = SidebarItem.folder("Pull requests", parent: pinned.id)
        live.liveFolder = LiveFolderData()
        var inLive = SidebarItem.folder("Repo", parent: live.id)
        let livePage = tab(live.id), innerPage = tab(inLive.id)
        inLive.children = [innerPage.id]
        live.children = [livePage.id, inLive.id]
        pinned.children = [live.id]
        var favorites = SidebarItem.container(.favorites(spaceID: space))
        var favoriteFolder = SidebarItem.folder("Daily", parent: favorites.id)
        let favoritePage = tab(favoriteFolder.id)
        favoriteFolder.children = [favoritePage.id]
        favorites.children = [favoriteFolder.id]
        var today = SidebarItem.container(.today(spaceID: space))
        var split = SidebarItem.split(parent: today.id)
        let pane = tab(split.id)
        split.children = [pane.id]
        today.children = [split.id]
        let item = lookup([pinned, live, inLive, livePage, innerPage, favorites, favoriteFolder, favoritePage, today, split, pane])
        for id in [livePage.id, innerPage.id, favoritePage.id, pane.id] {
            #expect(GroupLinkClick.slot(Self.link, from: id, clickModifiers: Self.option | Self.shift, clickAge: 0.05, enabled: true,
                                        atTop: false, item: item) == nil)
        }
    }

    /// Off on a new Mac and in a settings.json that predates it, saved when on, and reported like every other switch, so
    /// how many people use it shows.
    @Test func theSwitchStartsOffAndIsReported() throws {
        #expect(!AppSettings().optionShiftClickOpensTabInGroup)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))).optionShiftClickOpensTabInGroup)
        var on = AppSettings()
        on.optionShiftClickOpensTabInGroup = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).optionShiftClickOpensTabInGroup)
        #expect(UsageStats.reportedSettings.contains("optionShiftClickOpensTabInGroup"))
        #expect(UsageStats.changedSettings(on)["optionShiftClickOpensTabInGroup"] == "true")
    }
}
