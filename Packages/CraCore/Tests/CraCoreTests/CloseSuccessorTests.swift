import CraCore
import Foundation
import Testing

/// The tab shown after a close (Arc 1.171, GitHub #105; walking further back than Arc, #1443). The cases are the runs on
/// Arc, each with the tabs the window showed before, newest first.
struct CloseSuccessorTests {
    // Today, top to bottom; S is pinned.
    let today = ["C", "B", "A", "D"]

    @Test func sidebarOrderTakesTheRowBelowThenAbove() {
        let rows = ["A", "B", "C", "D"]
        #expect(CloseSuccessor.inSidebarOrder(closing: "A", list: rows) == "B")
        #expect(CloseSuccessor.inSidebarOrder(closing: "B", list: rows) == "C")
        #expect(CloseSuccessor.inSidebarOrder(closing: "D", list: rows) == "C")
        #expect(CloseSuccessor.inSidebarOrder(closing: "A", list: ["A"]) == nil)
        #expect(CloseSuccessor.inSidebarOrder(closing: "hidden", list: rows) == nil)
    }

    @Test func preferringAboveFallsBackBelowOnlyAtTheTop() {
        let rows = ["A", "B", "C"]
        #expect(CloseSuccessor.inSidebarOrder(closing: "C", list: rows, prefer: .above) == "B")
        #expect(CloseSuccessor.inSidebarOrder(closing: "B", list: rows, prefer: .above) == "A")
        #expect(CloseSuccessor.inSidebarOrder(closing: "A", list: rows, prefer: .above) == "B")
        #expect(CloseSuccessor.inSidebarOrder(closing: "A", list: ["A"], prefer: .above) == nil)
        #expect(CloseSuccessor.inSidebarOrder(closing: "hidden", list: rows, prefer: .above) == nil)
    }

    @Test func existingSidebarOrderKeepsBelowAndRemembersAboveWhileOff() throws {
        let existing = Data(#"{"followSidebarOrderOnClose":true}"#.utf8)
        var settings = try JSONDecoder().decode(AppSettings.self, from: existing)
        #expect(settings.followSidebarOrderOnClose)
        #expect(settings.sidebarCloseDirection == .below)
        settings.sidebarCloseDirection = .above
        settings.followSidebarOrderOnClose = false
        let saved = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(AppSettings.self, from: saved)
        #expect(!restored.followSidebarOrderOnClose)
        #expect(restored.sidebarCloseDirection == .above)
    }

    @Test func sidebarOrderIsOffByDefaultAndSaved() throws {
        var settings = AppSettings()
        #expect(!settings.followSidebarOrderOnClose)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.followSidebarOrderOnClose)
        settings.followSidebarOrderOnClose = true
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).followSidebarOrderOnClose)
    }

    func next(_ closing: String, before: [String], loaded: Set<String>, list: [String]? = nil) -> String? {
        CloseSuccessor.next(closing: closing, shownBefore: before, counts: loaded.contains, list: list ?? today)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/105"))
    func backToTheTabShownBeforeWhileItHasAPage() {
        // A opened from S in the background, reached from D: back to D, not to S.
        #expect(next("A", before: ["D"], loaded: ["S", "D", "A"]) == "D")
        // A pinned tab goes back the same way.
        #expect(next("S", before: ["P2"], loaded: ["S", "P2"], list: []) == "P2")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/105"))
    func aPreviousTabWithoutAPageDoesNotCount() {
        // Closed (a pinned tab's ⌘W) or not loaded since launch: the neighbour above instead.
        #expect(next("D", before: ["S"], loaded: ["D"]) == "A")
        #expect(next("B", before: ["D"], loaded: ["B"]) == "C")
        // A pinned tab hands over to nothing, even with other pages loaded.
        #expect(next("P2", before: ["S"], loaded: ["P2", "C"], list: []) == nil)
        #expect(next("S", before: [], loaded: ["S"], list: []) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/105"))
    func theNeighbourAboveThenBelow() {
        #expect(next("B", before: [], loaded: []) == "C")
        #expect(next("C", before: ["B"], loaded: ["C"]) == "B")
        #expect(next("C", before: [], loaded: []) == "B")
        #expect(next("D", before: [], loaded: []) == "A")
        // The last tab: nothing (Arc doesn't load a pinned tab instead).
        #expect(next("C", before: [], loaded: [], list: ["C"]) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/105"))
    func aPinnedSplitHandsOverToNothing() {
        #expect(CloseSuccessor.afterPinned(closing: "PS", isSplit: true, shownBefore: ["D"], counts: { _ in true }) == nil)
        #expect(CloseSuccessor.afterPinned(closing: "F1", isSplit: false, shownBefore: ["D"], counts: { _ in true }) == "D")
        #expect(CloseSuccessor.afterPinned(closing: "F1", isSplit: false, shownBefore: ["D"], counts: { _ in false }) == nil)
    }

    /// #1443: pinned P1, pinned P2, a new tab T; closing T goes back to P2, and closing P2 then goes back to P1. Arc goes
    /// back one step only and shows nothing there (1.171, #105; 1.176.1, 9 Dec 2026); Cra walks on through the tabs shown
    /// before, as a Favorite's ⌘W does (#870), on Victor's word. Today V, Z, X, Y walked Z → X → Y → X → Z: close Z →
    /// X, close X → Y, where Arc takes the neighbour above, V.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1443"))
    func aSecondCloseWalksFurtherBack() {
        var shown = ShownTabs<String>()
        for tab in ["P1", "P2"] { shown.left(tab) }
        #expect(CloseSuccessor.afterPinned(closing: "T", isSplit: false, shownBefore: shown.newestFirst, counts: ["P1", "P2"].contains) == "P2")
        shown.left("T")
        #expect(CloseSuccessor.afterPinned(closing: "P2", isSplit: false, shownBefore: shown.newestFirst, counts: ["P1"].contains) == "P1",
                "T is closed, so back past it to P1")

        var today = ShownTabs<String>()
        for tab in ["V", "Z", "X", "Y", "X"] { today.left(tab) }
        #expect(next("Z", before: today.newestFirst, loaded: ["V", "Z", "X", "Y"], list: ["V", "Z", "X", "Y"]) == "X")
        today.left("Z")
        #expect(next("X", before: today.newestFirst, loaded: ["V", "Y"], list: ["V", "X", "Y"]) == "Y", "Y, shown before X, not V above")
        #expect(next("X", before: today.newestFirst, loaded: [], list: ["V", "X", "Y"]) == "V", "with nothing loaded to go back to: the neighbour above")
    }

    /// ⌘W on a tab right after a ⌘-click in it shows the tab the link opened, as Arc 1.177 and Dia 1.60 do (10 Dec 2026),
    /// not the tab shown before. B, then A; a ⌘-click on A opens 1 behind it (Cra puts it at the top: 1, A, B).
    @Test
    func closingTheTabALinkWasCommandClickedInShowsTheTabItOpened() {
        var shown = ShownTabs<String>()
        shown.left("B")
        let loaded: Set<String> = ["A", "B", "1", "2"]
        #expect(CloseSuccessor.next(closing: "A", opened: ["1"], shownBefore: shown.newestFirst, counts: loaded.contains,
                                    list: ["1", "A", "B"]) == "1", "1, not B shown before")
        // Two links ⌘-clicked, 1 then 2: the first one it opened, in Arc's order and Cra's.
        #expect(CloseSuccessor.next(closing: "A", opened: ["1", "2"], shownBefore: shown.newestFirst, counts: loaded.contains,
                                    list: ["2", "1", "A", "B"]) == "1")
        #expect(CloseSuccessor.next(closing: "A", opened: ["1", "2"], shownBefore: shown.newestFirst, counts: loaded.contains,
                                    list: ["A", "1", "2", "B"]) == "1")
        // One already closed: the next it opened.
        #expect(CloseSuccessor.next(closing: "A", opened: ["1", "2"], shownBefore: shown.newestFirst, counts: { $0 != "1" },
                                    list: ["2", "A", "B"]) == "2")
    }

    /// ⌘W on a tab a link opened goes back to the tab the link was clicked in, as Arc 1.177 and Dia 1.60 do, also after
    /// another tab was shown in between: B, A, a ⌘-click on A opens 1, then B, then 1.
    @Test
    func closingATabALinkOpenedGoesBackToItsOpener() {
        var shown = ShownTabs<String>()
        for tab in ["B", "A", "B"] { shown.left(tab) }
        let loaded: Set<String> = ["A", "B", "1"]
        #expect(CloseSuccessor.next(closing: "1", openedFrom: "A", shownBefore: shown.newestFirst, counts: loaded.contains,
                                    list: ["1", "A", "B"]) == "A", "A, not B shown before")
        // B, A, then 1 straight from A: A either way.
        var direct = ShownTabs<String>()
        for tab in ["B", "A"] { direct.left(tab) }
        #expect(CloseSuccessor.next(closing: "1", openedFrom: "A", shownBefore: direct.newestFirst, counts: loaded.contains,
                                    list: ["1", "A", "B"]) == "A")
    }

    /// The opener closed first: ⌘W on A shows 1, and ⌘W on 1 then walks back as before (#1443) to B, as Arc 1.177 and
    /// Dia 1.60 show B.
    @Test
    func withItsOpenerClosedATabALinkOpenedWalksBack() {
        var shown = ShownTabs<String>()
        shown.left("B")
        var loaded: Set<String> = ["A", "B", "1"]
        #expect(CloseSuccessor.next(closing: "A", opened: ["1"], shownBefore: shown.newestFirst, counts: loaded.contains,
                                    list: ["1", "A", "B"]) == "1")
        shown.left("A")
        loaded.remove("A")
        #expect(CloseSuccessor.next(closing: "1", openedFrom: "A", shownBefore: shown.newestFirst, counts: loaded.contains,
                                    list: ["1", "B"]) == "B")
    }

    /// A pinned tab or Favorite keeps the walk back, as in Arc 1.177 (A pinned, in a pinned folder or a Favorite): ⌘W on A
    /// after a ⌘-click in it shows B, shown before; ⌘W on the tab its next link opened goes back to A, shown before it.
    /// A tab a pinned tab opened goes back to the tab shown before, not to the pinned tab (Arc 1.171, #105). A pinned tab
    /// has no Today rows (`list` is empty), so neither the tab it opened nor its opener counts.
    @Test
    func aPinnedTabOrFavoriteKeepsTheWalkBack() {
        let loaded: Set<String> = ["A", "B", "1", "2"]
        #expect(CloseSuccessor.next(closing: "A", opened: ["1"], shownBefore: ["B"], counts: loaded.contains, list: []) == "B")
        #expect(CloseSuccessor.afterPinned(closing: "A", isSplit: false, shownBefore: ["B"], counts: loaded.contains) == "B")
        #expect(CloseSuccessor.afterDeselectedFavorite(closing: "A", isSplit: false, shownBefore: ["B"], counts: loaded.contains) == "B")
        #expect(CloseSuccessor.next(closing: "2", openedFrom: "A", shownBefore: ["A", "B"], counts: loaded.contains,
                                    list: ["2", "1", "B"]) == "A")
        #expect(CloseSuccessor.next(closing: "A", openedFrom: "S", shownBefore: ["D"], counts: ["S", "D", "A"].contains,
                                    list: today) == "D", "opened from pinned S, reached from D: back to D")
    }

    /// A tab a link opened counts only as a Today row in sight with its page: one hidden in a closed folder, one without a
    /// page and one in another space are passed over, as the walk back and the neighbour pass them over (#105).
    @Test
    func aLinkTabOutOfSightOrWithoutAPageDoesNotCount() {
        #expect(CloseSuccessor.next(closing: "A", opened: ["1"], shownBefore: ["B"], counts: ["A", "B", "1"].contains,
                                    list: ["A", "B"]) == "B", "1 is in a closed folder")
        #expect(CloseSuccessor.next(closing: "A", opened: ["1"], shownBefore: ["B"], counts: ["A", "B"].contains,
                                    list: ["1", "A", "B"]) == "B", "1 has no page")
        #expect(CloseSuccessor.next(closing: "1", openedFrom: "A", shownBefore: ["B"], counts: ["B", "1"].contains,
                                    list: ["1", "A", "B"]) == "B", "A has no page")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/105"))
    func theClosingTabIsNeverItsOwnSuccessor() {
        #expect(next("A", before: ["A"], loaded: ["A"]) == "B")
    }

    /// ⌘W on a Favorite only deselects it, its page left running, as in Arc 1.173.1 (#740: a test page's load time
    /// and counter carried on, and the server saw no second load). A pinned tab still unloads back to its pinned page.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/740"))
    func closingAFavoriteKeepsItsPage() {
        #expect(CloseSuccessor.pinnedClose(isFavorite: true) == .deselectKeepingPage)
        #expect(CloseSuccessor.pinnedClose(isFavorite: false) == .unloadToPinnedPage)
    }

    /// #841 asked whether ⌘W leaving a Favorite open is meant to be: it is, as in Arc. ⌘W on a silent Favorite
    /// deselects it and leaves its page running, at its pinned page or taken back there;
    /// one playing sound and Close Tab in its own right-click menu let the page go; a pinned tab in the list unloads.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/841"))
    func commandWOnAFavoriteDeselectsItAsInArc() {
        #expect(CloseSuccessor.pinnedClose(isFavorite: true) == .deselectKeepingPage)
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, awayFromPinnedPage: true) == .deselectGoingHome)
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, audible: true) == .unloadToPinnedPage)
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, fromItsMenu: true) == .unloadToPinnedPage)
        #expect(CloseSuccessor.pinnedClose(isFavorite: false) == .unloadToPinnedPage)
    }

    /// Close Tab in a Favorite's right-click menu closes it, as in Arc 1.173.1: its page is let go, and a click on the
    /// Favorite loads it again. Only ⌘W keeps the page running (#740). Before, the menu's Close Tab did what ⌘W does,
    /// so nothing let a Favorite's page go, and on a Favorite loaded in the background it did nothing at all.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/740"))
    func closeTabInAFavoritesMenuLetsItsPageGo() {
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, fromItsMenu: true) == .unloadToPinnedPage, "its menu's Close Tab unloads it")
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, fromItsMenu: false) == .deselectKeepingPage, "⌘W still keeps it (#740)")
        #expect(CloseSuccessor.pinnedClose(isFavorite: false, fromItsMenu: true) == .unloadToPinnedPage)
    }

    /// ⌘W on a Favorite playing sound closes it, as in Arc 1.174.2: a test video's page got `pagehide` on ⌘W and a click
    /// on the Favorite loaded it afresh, while a page without sound ran on (#740). 0.1.56 kept every Favorite's page, so a
    /// YouTube video played on after ⌘W (#803).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/803"))
    func closingAFavoritePlayingSoundLetsItsPageGo() {
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, audible: true) == .unloadToPinnedPage, "a video stops")
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, audible: false) == .deselectKeepingPage, "a silent page runs on (#740)")
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, fromItsMenu: true, audible: true) == .unloadToPinnedPage)
        #expect(CloseSuccessor.pinnedClose(isFavorite: false, audible: true) == .unloadToPinnedPage)
    }

    /// ⌘W on a silent Favorite away from its pinned page takes it back there, as in Arc 1.174.2: the pinned page loaded in
    /// the background at the moment of ⌘W, and a click on the Favorite showed that same load. 0.1.56 left it on the page
    /// it had moved to, so CRM tools pinned as Favorites no longer went back to their pinned page (#804).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/804"))
    func closingAFavoriteAwayFromItsPageTakesItBack() {
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, awayFromPinnedPage: true) == .deselectGoingHome)
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, awayFromPinnedPage: false) == .deselectKeepingPage, "on its page it runs on (#740)")
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, audible: true, awayFromPinnedPage: true) == .unloadToPinnedPage, "sound still closes it (#803)")
        #expect(CloseSuccessor.pinnedClose(isFavorite: true, fromItsMenu: true, awayFromPinnedPage: true) == .unloadToPinnedPage)
        #expect(CloseSuccessor.pinnedClose(isFavorite: false, awayFromPinnedPage: true) == .unloadToPinnedPage)
    }

    /// ⌘W on Favorites one after another (F1, F2, F3 opened in turn) went F3 → F2 → F3 → F2 in 0.1.58: since #740 a
    /// Favorite closed with ⌘W keeps its page, so it still counted as the tab shown before the next one. In Arc each ⌘W
    /// goes one further back through the Favorites visited before (Discord report, 26 Nov 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/870"))
    func repeatedCmdWOnFavoritesWalksBackThroughTheOnesVisitedBefore() {
        var shown = ShownTabs<String>()
        shown.left("F1"); shown.left("F2")                // F1 → F2 → F3: F3 on screen
        var closed: Set<String> = []
        let loaded: Set<String> = ["F1", "F2", "F3"]
        func close(_ id: String) -> String? {
            closed.insert(id)
            let next = CloseSuccessor.afterDeselectedFavorite(closing: id, isSplit: false, shownBefore: shown.newestFirst) {
                CloseSuccessor.counts(hasPage: loaded.contains($0), closedWithCmdW: closed.contains($0))
            }
            if let next { shown.left(id); closed.remove(next) }
            return next
        }
        #expect(close("F3") == "F2")
        #expect(close("F2") == "F1", "not back to F3, closed with ⌘W a moment ago")
        #expect(close("F1") == nil, "every Favorite left was closed: nothing to go back to")
    }

    /// A Favorite closed with ⌘W is closed though its page runs on: no close goes back to it, Today tabs' included.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/870"))
    func aFavoriteClosedWithCmdWIsNotSomewhereToGoBackTo() {
        #expect(!CloseSuccessor.counts(hasPage: true, closedWithCmdW: true))
        #expect(CloseSuccessor.counts(hasPage: true, closedWithCmdW: false))
        #expect(!CloseSuccessor.counts(hasPage: false, closedWithCmdW: false))
        // F → A, back to F, ⌘W on F → A; closing A then hands over to its neighbour, not back to F.
        #expect(CloseSuccessor.next(closing: "A", shownBefore: ["F"], counts: { CloseSuccessor.counts(hasPage: true, closedWithCmdW: $0 == "F") },
                                    list: today) == "B")
    }

    /// The walk skips what isn't open and stops at the newest tab that is: one without a page, one in another space (the
    /// caller leaves those out of `counts`) or one closed with ⌘W is passed over. A Favorite split still hands over to
    /// nothing, as a pinned split does (Arc 1.171).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/870"))
    func theWalkSkipsWhatIsNotOpen() {
        let before = ["F2", "T", "F1", "D"]
        #expect(CloseSuccessor.afterDeselectedFavorite(closing: "F3", isSplit: false, shownBefore: before) { $0 != "F2" } == "T")
        #expect(CloseSuccessor.afterDeselectedFavorite(closing: "F3", isSplit: false, shownBefore: before) { $0 == "D" } == "D")
        #expect(CloseSuccessor.afterDeselectedFavorite(closing: "F3", isSplit: false, shownBefore: ["F3", "F2"]) { _ in true } == "F2")
        #expect(CloseSuccessor.afterDeselectedFavorite(closing: "FS", isSplit: true, shownBefore: before) { _ in true } == nil)
    }

    /// The tabs a window showed, newest first: each appears once, at the place it was last left, and the list is capped.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/870"))
    func shownTabsKeepsEachTabOnceNewestFirst() {
        var shown = ShownTabs<Int>(limit: 3)
        for id in [1, 2, 3, 2, 4] { shown.left(id) }
        #expect(shown.newestFirst == [4, 2, 3])
        shown.replace(3, with: 9)
        #expect(shown.newestFirst == [4, 2, 9])
    }
}
