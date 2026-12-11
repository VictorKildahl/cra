import CraCore
import Foundation
import Testing

/// The pop-ups Chromium blocked on a page and the button that opens them. A shared folder's
/// Open All opened one tab in Cra and lost the rest without a word (GitHub #357).
struct BlockedPopupsTests {
    /// Open All on crabrowser.app/folder: one click may open one tab, Chromium blocks the other
    /// three, and every one of them can be opened from the button.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/357"))
    func blockedPopupsWaitToBeOpened() {
        var popups = BlockedPopups()
        #expect(popups.waiting.isEmpty)
        popups.update(ids: [0, 1, 2], urls: ["https://a.example/", "https://b.example/x", "https://c.example/"])
        #expect(popups.waiting.map(\.url) == ["https://a.example/", "https://b.example/x", "https://c.example/"])

        #expect(popups.open(1).map(\.url) == ["https://b.example/x"])
        #expect(popups.waiting.map(\.id) == [0, 2])
        // Chromium still lists the one Cra opened; it stays hidden.
        popups.update(ids: [0, 1, 2], urls: ["https://a.example/", "https://b.example/x", "https://c.example/"])
        #expect(popups.waiting.map(\.id) == [0, 2])

        #expect(popups.open(nil).map(\.id) == [0, 2])
        #expect(popups.waiting.isEmpty)
        #expect(popups.open(nil).isEmpty)
    }

    /// The page navigated: Chromium clears its list, and a later block starts the button again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/357"))
    func navigationClearsTheList() {
        var popups = BlockedPopups()
        popups.update(ids: [0, 1], urls: ["https://a.example/", "https://b.example/"])
        _ = popups.open(0)
        popups.update(ids: [], urls: [])
        #expect(popups.waiting.isEmpty)
        #expect(popups.opened.isEmpty)
        popups.update(ids: [2], urls: ["https://c.example/"])
        #expect(popups.waiting.map(\.id) == [2])
    }

    /// The folder page asks for every tab on the first click, then opens the next one per click: a
    /// tab it opened itself goes off the button, and an address asked for twice is listed once.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/357"))
    func pageOpeningATabTakesItOffTheList() {
        var popups = BlockedPopups()
        popups.update(ids: [0, 1, 2], urls: ["https://b.example/", "https://c.example/", "https://d.example/"])
        let first = popups.markOpened(url: "https://b.example/")
        let again = popups.markOpened(url: "https://b.example/")
        let other = popups.markOpened(url: "https://elsewhere.example/")
        #expect(first && !again && !other)
        #expect(popups.waiting.map(\.url) == ["https://c.example/", "https://d.example/"])
        // The page asked for c and d again; Chromium lists them twice.
        popups.update(ids: [0, 1, 2, 3, 4], urls: ["https://b.example/", "https://c.example/", "https://d.example/",
                                                   "https://c.example/", "https://d.example/"])
        #expect(popups.waiting.map(\.id) == [1, 2])
        // Opening c opens it once and takes both of its entries off.
        let c = popups.open(1)
        #expect(c.map(\.url) == ["https://c.example/"])
        #expect(popups.waiting.map(\.url) == ["https://d.example/"])
        let rest = popups.open(nil)
        #expect(rest.map(\.url) == ["https://d.example/"])
        #expect(popups.waiting.isEmpty)
    }

    /// Where a page's pop-ups p1, p2, p3 land on Open All, by Settings ▸ Links ▸ "Open background tabs
    /// below the current tab" (`setting`), `newTabsAtTop`, where the page is and which pop-ups a route
    /// sends to Work. `today` is the page's Today top to bottom and `work` Work's: a and z around the
    /// page, l1 and l2 the links it opened before, x and left the other tabs of its folder and split,
    /// w the tab Work had.
    struct Case: Sendable {
        enum Page: String, Sendable { case today, afterLinks = "after its links", folder, split, pinned, favorite }
        var setting: Bool
        var newTabsAtTop = true
        var page: Page
        var routed: [String] = []
        var today: String
        var work = "w"
    }

    static let cases: [Case] = [
        // Below the page after its earlier links, so they open first to last. Open All opened them last
        // first, and the first, in front, went straight below the page: page | p1 | p3 | p2.
        .init(setting: true, page: .today, today: "a | page | p1 | p2 | p3 | z"),
        .init(setting: true, page: .afterLinks, today: "a | page | l1 | l2 | p1 | p2 | p3 | z"),
        .init(setting: true, page: .folder, today: "a | {x , page , p1 , p2 , p3} | z"),
        .init(setting: true, page: .split, today: "a | [left + page] | p1 | p2 | p3 | z"),
        // No slot below the page: where new tabs go, the top or the bottom of Today.
        .init(setting: true, page: .pinned, today: "p1 | p2 | p3 | a | z"),
        .init(setting: true, newTabsAtTop: false, page: .pinned, today: "a | z | p1 | p2 | p3"),
        .init(setting: true, newTabsAtTop: false, page: .favorite, today: "a | z | p1 | p2 | p3"),
        // A route to Work: where new tabs go there, whatever the page's slot; the others stay with the page.
        .init(setting: true, page: .today, routed: ["p1", "p2", "p3"], today: "a | page | z", work: "p1 | p2 | p3 | w"),
        .init(setting: true, newTabsAtTop: false, page: .today, routed: ["p1", "p2", "p3"], today: "a | page | z",
              work: "w | p1 | p2 | p3"),
        .init(setting: true, page: .afterLinks, routed: ["p2"], today: "a | page | l1 | l2 | p1 | p3 | z", work: "p2 | w"),
        .init(setting: true, newTabsAtTop: false, page: .pinned, routed: ["p1"], today: "a | z | p2 | p3", work: "w | p1"),
        // Only p1 stays with the page: it lines up after the page's links, as one pop-up alone does.
        .init(setting: true, page: .afterLinks, routed: ["p2", "p3"], today: "a | page | l1 | l2 | p1 | z", work: "p2 | p3 | w"),
        // The setting off: straight below the page, before its earlier links, as before.
        .init(setting: false, page: .today, today: "a | page | p1 | p2 | p3 | z"),
        .init(setting: false, page: .afterLinks, today: "a | page | p1 | p2 | p3 | l1 | l2 | z"),
        .init(setting: false, page: .folder, today: "a | {x , page , p1 , p2 , p3} | z"),
        .init(setting: false, page: .split, today: "a | [left + page] | p1 | p2 | p3 | z"),
        .init(setting: false, page: .pinned, today: "p1 | p2 | p3 | a | z"),
        .init(setting: false, newTabsAtTop: false, page: .pinned, today: "a | z | p1 | p2 | p3"),
        .init(setting: false, page: .favorite, today: "p1 | p2 | p3 | a | z"),
        .init(setting: false, page: .today, routed: ["p1", "p2", "p3"], today: "a | page | z", work: "p1 | p2 | p3 | w"),
        .init(setting: false, newTabsAtTop: false, page: .today, routed: ["p1", "p2", "p3"], today: "a | page | z",
              work: "w | p1 | p2 | p3"),
        .init(setting: false, page: .today, routed: ["p2"], today: "a | page | p1 | p3 | z", work: "p2 | w"),
    ]

    /// Open All puts the pop-ups in the page's order, side by side wherever they land, the first one
    /// shown.
    @Test(arguments: cases)
    func openAllKeepsThePagesOrder(_ c: Case) {
        var sidebar = OpenAllSidebar(page: c.page)
        let shown = sidebar.openAll(["p1", "p2", "p3"], setting: c.setting, newTabsAtTop: c.newTabsAtTop, routed: Set(c.routed))
        #expect(sidebar.today == c.today)
        #expect(sidebar.work == c.work)
        #expect(shown == ["p1"])
    }

    /// What `BlockedPopups.openings` itself returns: the order to open in, each one's placement and
    /// which is shown. Each pop-up is `p1`, `p2`, `p3`; a route sends `routed` away.
    struct Opened: Sendable {
        var setting: Bool
        var hasSlot = true
        /// The page is a pinned tab or a favorite, whose pop-ups line up in Today with the setting on.
        var pinnedPage = false
        var newTabsAtTop = true
        var popups = ["p1", "p2", "p3"]
        var routed: [String] = []
        /// The order to open, as `name` (an `after` suffix when `afterEarlierLinks`, a `*` when shown).
        var order: [String]
    }

    static let openedCases: [Opened] = [
        .init(setting: true, order: ["p1 after*", "p2 after", "p3 after"]),
        .init(setting: true, hasSlot: false, order: ["p3 after", "p2 after", "p1 after*"]),
        .init(setting: false, order: ["p3", "p2", "p1*"]),
        .init(setting: false, newTabsAtTop: false, order: ["p3", "p2", "p1*"]),
        .init(setting: true, hasSlot: false, newTabsAtTop: false, order: ["p1 after*", "p2 after", "p3 after"]),
        .init(setting: false, hasSlot: false, order: ["p3", "p2", "p1*"]),
        .init(setting: false, hasSlot: false, newTabsAtTop: false, order: ["p1*", "p2", "p3"]),
        // A pinned page's pop-ups line up in Today after its list, first to last, with the setting on.
        .init(setting: true, hasSlot: false, pinnedPage: true, order: ["p1 after*", "p2 after", "p3 after"]),
        .init(setting: false, hasSlot: false, pinnedPage: true, order: ["p3", "p2", "p1*"]),
        // With the setting on, every pop-up lines up after the page's list, however many stay with the page.
        .init(setting: true, routed: ["p1", "p2", "p3"], order: ["p3 after", "p2 after", "p1 after*"]),
        .init(setting: true, newTabsAtTop: false, routed: ["p1", "p2", "p3"], order: ["p1 after*", "p2 after", "p3 after"]),
        .init(setting: true, routed: ["p2"], order: ["p1 after*", "p3 after", "p2 after"]),
        .init(setting: true, routed: ["p2", "p3"], order: ["p1 after*", "p3 after", "p2 after"]),
        .init(setting: true, popups: ["p1"], order: ["p1 after*"]),
        .init(setting: true, hasSlot: false, popups: ["p1"], order: ["p1 after*"]),
    ]

    @Test(arguments: openedCases)
    func openingsAreInThePagesOrder(_ c: Opened) {
        let picked = c.popups.enumerated().map { BlockedPopups.Popup(id: $0.offset, url: "https://\($0.element).example/") }
        let route = { (url: String) in c.routed.contains { url == "https://\($0).example/" } ? UUID() : nil }
        let got = BlockedPopups.openings(picked, backgroundTabsBelowCurrent: c.setting, pageHasSlot: c.hasSlot, pinnedPage: c.pinnedPage,
                                         newTabsAtTop: c.newTabsAtTop, routedSpace: route).map {
            String($0.popup.url.dropFirst("https://".count).prefix { $0 != "." })
                + ($0.afterEarlierLinks ? " after" : "") + ($0.shown ? "*" : "")
        }
        #expect(got == c.order)
    }

    /// One pop-up picked, from the menu or alone in Open All, with the setting on and links the page
    /// opened before, lines up after those links, as a link opened in front now goes. It went straight
    /// below the page, above them.
    @Test func onePickedPopupLinesUpAfterThePagesLinks() {
        var sidebar = OpenAllSidebar(page: .afterLinks)
        #expect(sidebar.openAll(["p1"], setting: true, newTabsAtTop: true, routed: []) == ["p1"])
        #expect(sidebar.today == "a | page | l1 | l2 | p1 | z")
    }

    @Test func mismatchedListsPairByIndex() {
        var popups = BlockedPopups()
        popups.update(ids: [4, 5, 6], urls: ["https://a.example/"])
        #expect(popups.waiting == [.init(id: 4, url: "https://a.example/")])
    }

    @Test func menuWords() {
        #expect(BlockedPopups.buttonTitle(count: 1) == "Pop-up Blocked")
        #expect(BlockedPopups.buttonTitle(count: 3) == "Pop-ups Blocked")
        #expect(BlockedPopups.heading(count: 1) == "1 Pop-up Blocked on This Page")
        #expect(BlockedPopups.heading(count: 3) == "3 Pop-ups Blocked on This Page")
        #expect(BlockedPopups.openAllTitle(count: 3) == "Open All 3 Pop-ups")
        #expect(BlockedPopups.menuTitle(url: "https://www.example.com/") == "example.com")
        #expect(BlockedPopups.menuTitle(url: "https://example.com/a/") == "example.com/a/")
        #expect(BlockedPopups.menuTitle(url: "about:blank") == "about:blank")
        let long = "https://example.com/" + String(repeating: "x", count: 80)
        #expect(BlockedPopups.menuTitle(url: long).count == 60)
        #expect(BlockedPopups.menuTitle(url: long).hasSuffix("…"))
    }

    /// Chrome's setting is per site, for web pages only.
    @Test func allowsWebSitesOnly() {
        #expect(BlockedPopups.allowTitle(pageURL: "https://www.crabrowser.app/folder#abc") == "Always Allow Pop-ups from crabrowser.app")
        #expect(BlockedPopups.allowTitle(pageURL: "http://localhost:3000/") == "Always Allow Pop-ups from localhost")
        #expect(BlockedPopups.allowTitle(pageURL: "file:///Users/me/page.html") == nil)
        #expect(BlockedPopups.allowTitle(pageURL: "cra://settings") == nil)
    }
}

extension BlockedPopupsTests.Opened: CustomTestStringConvertible {
    var testDescription: String {
        "setting \(setting ? "on" : "off"), \(hasSlot ? "slot" : "no slot")\(pinnedPage ? ", pinned page" : ""), "
            + "new tabs at the \(newTabsAtTop ? "top" : "bottom"), "
            + popups.joined(separator: " ") + (routed.isEmpty ? "" : ", \(routed.joined(separator: " ")) routed")
    }
}

extension BlockedPopupsTests.Case: CustomTestStringConvertible {
    var testDescription: String {
        "setting \(setting ? "on" : "off"), new tabs at the \(newTabsAtTop ? "top" : "bottom"), page \(page.rawValue)"
            + (routed.isEmpty ? "" : ", \(routed.joined(separator: " ")) routed")
    }
}

/// Open All over a small sidebar: the page's space and Work. Each tab goes where
/// `BrowserManager.openLinkTab` and `SidebarStore.createTab` put a link's tab: to Work's Today when a
/// route sends it there, else into the slot `LinkTabPlacement` gives below the page, else to the
/// page's Today, at the top with `newTabsAtTop` and the bottom without.
private struct OpenAllSidebar {
    private var s: LinkTabPlacementTests.Sidebar
    private let page: UUID, workToday: UUID, workSpace = UUID()
    /// A pinned tab or a favorite, as `SidebarStore.isPinned` says.
    private let pinnedPage: Bool

    init(page place: BlockedPopupsTests.Case.Page) {
        pinnedPage = place == .pinned || place == .favorite
        var s = LinkTabPlacementTests.Sidebar()
        let workToday = s.add(.container(.today(spaceID: workSpace)))
        s.tab(Self.url("w"), in: workToday)
        s.tab(Self.url("a"), in: s.today)
        let page: UUID
        switch place {
        case .today, .afterLinks:
            page = s.tab(Self.url("page"), in: s.today)
        case .folder:
            let folder = s.add(.folder("Folder", parent: s.today))
            s.tab(Self.url("x"), in: folder)
            page = s.tab(Self.url("page"), in: folder)
        case .split:
            let split = s.add(.split(parent: s.today))
            s.tab(Self.url("left"), in: split)
            page = s.tab(Self.url("page"), in: split)
        case .pinned:
            page = s.tab(Self.url("page"), in: s.pinned)
        case .favorite:
            page = s.tab(Self.url("page"), in: s.add(.container(.favorites(spaceID: UUID()))))
        }
        if place == .afterLinks {
            s.tab(Self.url("l1"), in: s.today, from: page)
            s.tab(Self.url("l2"), in: s.today, from: page)
        }
        s.tab(Self.url("z"), in: s.today)
        (self.s, self.page, self.workToday) = (s, page, workToday)
    }

    /// Opens `names` as the page's pop-ups in the order `BlockedPopups.openings` gives, and returns the
    /// ones it opened in front.
    mutating func openAll(_ names: [String], setting: Bool, newTabsAtTop: Bool, routed: Set<String>) -> [String] {
        let picked = names.enumerated().map { BlockedPopups.Popup(id: $0.offset, url: Self.url($0.element)) }
        let workSpace = workSpace, route = { (url: String) in routed.contains(Self.name(url)) ? workSpace : nil }
        let today = s.today
        let pageHasSlot = LinkTabPlacement.belowSource(page, afterEarlierLinks: false, today: today) { s.items[$0] } != nil
        var shown: [String] = []
        for o in BlockedPopups.openings(picked, backgroundTabsBelowCurrent: setting, pageHasSlot: pageHasSlot, pinnedPage: pinnedPage,
                                        newTabsAtTop: newTabsAtTop, routedSpace: route) {
            let routedHere = route(o.popup.url) != nil
            let slot = routedHere ? nil
                : LinkTabPlacement.belowSource(page, afterEarlierLinks: o.afterEarlierLinks, today: today) { s.items[$0] }
            let parent = slot?.parent ?? (routedHere ? workToday : s.today)
            var tab = SidebarItem.tab(o.popup.url, parent: parent)
            if case .tab(var d) = tab.data { d.referrerID = page; tab.data = .tab(d) }
            s.items[tab.id] = tab
            let end = s.items[parent]!.children.count
            s.items[parent]!.children.insert(tab.id, at: slot?.index ?? (newTabsAtTop ? 0 : end))
            if o.shown { shown.append(Self.name(o.popup.url)) }
        }
        return shown
    }

    var today: String { rows(s.today) }
    var work: String { rows(workToday) }

    private func rows(_ parent: UUID) -> String { s.items[parent]!.children.map(row).joined(separator: " | ") }

    private func row(_ id: UUID) -> String {
        let item = s.items[id]!
        if item.isSplit { return "[" + item.children.map(row).joined(separator: " + ") + "]" }
        if item.isFolder { return "{" + item.children.map(row).joined(separator: " , ") + "}" }
        return Self.name(item.tab!.url)
    }

    private static func url(_ name: String) -> String { "https://\(name).example/" }
    private static func name(_ url: String) -> String { String(url.dropFirst("https://".count).prefix { $0 != "." }) }
}
