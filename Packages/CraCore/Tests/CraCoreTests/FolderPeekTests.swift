import CraCore
import Testing

/// A closed folder keeps its open tab in sight (Arc 1.171, GitHub #85).
struct FolderPeekTests {
    // Pinned: outer ▸ inner ▸ tab, both closed unless a test opens them.
    let outer = "outer", inner = "inner", tab = "tab", other = "other"

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func outermostClosedFolderHostsTheTab() {
        #expect(FolderPeek.host(folders: [outer, inner], isExpanded: { _ in false }) == outer)
        #expect(FolderPeek.host(folders: [outer, inner], isExpanded: { $0 == outer }) == inner)
        #expect(FolderPeek.host(folders: [outer, inner], isExpanded: { _ in true }) == nil)
        #expect(FolderPeek.host(folders: [String](), isExpanded: { _ in false }) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func openingATabInClosedFoldersPeeksItUnderTheOutermost() {
        let peeks = FolderPeek.opening(tab, folders: [outer, inner], isExpanded: { _ in false }, peeks: [:])
        #expect(peeks == [outer: [tab]])
        // Again: nothing changes. Another tab joins the same peek, the first one stays (Arc).
        #expect(FolderPeek.opening(tab, folders: [outer, inner], isExpanded: { _ in false }, peeks: peeks) == peeks)
        #expect(FolderPeek.opening(other, folders: [outer], isExpanded: { _ in false }, peeks: peeks) == [outer: [tab, other]])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func openingATabInOpenFoldersPeeksNothing() {
        #expect(FolderPeek.opening(tab, folders: [outer, inner], isExpanded: { _ in true }, peeks: [:]).isEmpty)
        #expect(FolderPeek.opening(tab, folders: [String](), isExpanded: { _ in false }, peeks: [:]).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func openingTheFolderDropsItsPeekClosingKeepsTheOpenTab() {
        let peeks = [outer: [tab, other]]
        #expect(FolderPeek.expanding(outer, true, openTabInside: tab, peeks: peeks).isEmpty)
        #expect(FolderPeek.expanding(outer, false, openTabInside: tab, peeks: [:]) == [outer: [tab]])
        #expect(FolderPeek.expanding(outer, false, openTabInside: nil, peeks: peeks).isEmpty)
        // Other folders' peeks are left alone.
        #expect(FolderPeek.expanding(inner, true, openTabInside: nil, peeks: peeks) == peeks)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/213"))
    func aClickOpensAClosedFolderEvenWithItsOpenTabInSight() {
        #expect(FolderPeek.clickOpens(expanded: false))
        #expect(!FolderPeek.clickOpens(expanded: true))
        // Opened, the folder shows all of it; closed again, only the open tab stays in sight.
        #expect(FolderPeek.expanding(outer, true, openTabInside: tab, peeks: [outer: [tab]]).isEmpty)
        #expect(FolderPeek.expanding(outer, false, openTabInside: tab, peeks: [:]) == [outer: [tab]])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func closingAFolderKeepsOnlyTheOpenTab() {
        // Closing it keeps only the open tab: a peek of another tab goes, the open tab's stays.
        #expect(FolderPeek.expanding(outer, false, openTabInside: nil, peeks: [outer: [other]]).isEmpty)
        #expect(FolderPeek.expanding(outer, false, openTabInside: tab, peeks: [outer: [tab, other]]) == [outer: [tab]])
    }

    /// #557: open a tab inside a folder, close the folder, pick a tab outside it. The tab stays under the
    /// closed folder, as in Arc (the peek is saved per window and stays after another tab is picked);
    /// only opening the folder or closing the tab takes it out.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/557"))
    func closingAFolderOnItsTabKeepsTheTabAfterAnotherIsPicked() {
        let closed = FolderPeek.expanding(outer, false, openTabInside: tab, peeks: [:])
        #expect(closed == [outer: [tab]])
        // Picking a tab outside every folder changes no peek.
        #expect(FolderPeek.opening(other, folders: [], isExpanded: { _ in false }, peeks: closed) == closed)
        #expect(FolderPeek.listed(in: outer, peeks: closed, tabsInside: [other, tab]) == [tab])
        // Opening the folder or closing the tab (⌘W) are what take it out.
        #expect(FolderPeek.expanding(outer, true, openTabInside: nil, peeks: closed).isEmpty)
        #expect(FolderPeek.removing(tab, peeks: closed).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func closingATabDropsItFromEveryPeek() {
        let peeks = [outer: [tab, other], inner: [tab]]
        #expect(FolderPeek.removing(tab, peeks: peeks) == [outer: [other]])
        #expect(FolderPeek.removing(other, peeks: [outer: [other]]).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/85"))
    func listedRowsFollowTheSidebarAndSkipTabsThatLeft() {
        let peeks = [outer: [other, tab, "moved away"]]
        #expect(FolderPeek.listed(in: outer, peeks: peeks, tabsInside: ["a", tab, other]) == [tab, other])
        #expect(FolderPeek.listed(in: inner, peeks: peeks, tabsInside: [tab]).isEmpty)
    }

    /// Arc's − on a closed folder, "Close This Folder" (#1493, gdHabits 14 Dec, Arc's recording): one press closes every
    /// open tab inside the folder, the one in sight and the loaded ones Arc keeps out of sight, so no other tab of the
    /// folder takes its place under it and asks for another press. Sidebar order, nested folders included.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1493"))
    func closeThisFolderClosesEveryOpenTabInside() {
        let inside = ["a", "b", "c", "d"]
        let loaded: Set<String> = ["a", "c"]
        #expect(FolderPeek.closedByMinus(inSight: ["c"], isLoaded: loaded.contains, tabsInside: inside) == ["a", "c"])
        #expect(FolderPeek.closedByMinus(inSight: ["b"], isLoaded: loaded.contains, tabsInside: inside) == ["a", "b", "c"])
        #expect(FolderPeek.closedByMinus(inSight: [], isLoaded: { _ in false }, tabsInside: inside).isEmpty)
    }
}
