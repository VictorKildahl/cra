import CraCore
import Testing

struct LittleBarRowsTests {
    /// GitHub #599: picking a page in a Little Window's address bar sometimes brought the browser
    /// window forward instead: the row was an open tab's ("Switch to Tab") or an archived page's
    /// ("Restore"). In a Little Window both load their page in the window.
    @Test(.bug("https://github.com/crabrowser/cra/issues/599"))
    func littleWindowLoadsOpenTabsAndArchivedPagesInPlace() {
        #expect(LittleBarRows.action(for: .openTab, in: .littleWindow, tabsScope: false) == .loadInWindow)
        #expect(LittleBarRows.action(for: .archivedPage, in: .littleWindow, tabsScope: false) == .loadInWindow)
    }

    /// Scoped to a space's tabs ("%" then Tab), the bar was asked for a tab: that still switches.
    @Test func tabsScopeStillSwitches() {
        #expect(LittleBarRows.action(for: .openTab, in: .littleWindow, tabsScope: true) == .browserWindow)
    }

    /// The browser window's bar and a Peek's switch and restore as before (#379).
    @Test func browserWindowAndPeekKeepTheirRows() {
        for window in [CommandBarOpening.Window.browser, .peek] {
            for row in [LittleBarRows.Row.openTab, .archivedPage] {
                #expect(LittleBarRows.action(for: row, in: window, tabsScope: false) == .browserWindow)
                #expect(LittleBarRows.action(for: row, in: window, tabsScope: true) == .browserWindow)
            }
        }
    }

    /// ⌘L on a page, then an archived tab's row: a split's pane kept its page and the tab came back on its own, in the
    /// Space it was closed in (Discord, 23 Dec 2026). The row's page loads where the address is edited, as a visited
    /// page's does.
    @Test func editingAnAddressLoadsAnArchivedPageInPlace() {
        #expect(LittleBarRows.action(for: .archivedPage, in: .browser, tabsScope: false, editingAddress: true) == .loadInWindow)
    }

    /// An open tab's row still switches to it, from ⌘L too, and ⌘T's archived row still restores its tab.
    @Test func openTabsAndNewTabsArchivedRowsAreAsBefore() {
        #expect(LittleBarRows.action(for: .openTab, in: .browser, tabsScope: false, editingAddress: true) == .browserWindow)
        #expect(LittleBarRows.action(for: .openTab, in: .browser, tabsScope: true, editingAddress: true) == .browserWindow)
        #expect(LittleBarRows.action(for: .archivedPage, in: .browser, tabsScope: false, editingAddress: false) == .browserWindow)
    }
}
