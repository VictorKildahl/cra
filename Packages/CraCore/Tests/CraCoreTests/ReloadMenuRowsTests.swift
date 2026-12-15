import CraCore
import Testing

/// The reload menu (the ⌄ after ↻ and ↻'s right-click) has Arc's rows and no others between them: Arc 1.177's
/// BrowserNavigationButtons has only "Refresh (Ignore Cache)" and "Clear Cookies and Refresh" beside Reload
/// (read from Victor's own Arc, 15 Dec 2026; giladgd's screenshot in #942 shows the same menu). Clear Cache and
/// Clear Site Data stay in the View menu, the site menu's … and the command bar (Victor, 15 Dec: "do what Arc does").
struct ReloadMenuRowsTests {
    @Test("The reload menu is Arc's: Reload, Refresh (Ignore Cache), then Clear Cookies and Refresh",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func onlyArcsClearRow() {
        #expect(ReloadMenuRows.sections == [
            ["reload", "hardReload"],
            ["clearCookies"],
            ["viewSource", "devTools"],
        ])
        #expect(!ReloadMenuRows.sections.joined().contains("clearCache"))
        #expect(!ReloadMenuRows.sections.joined().contains("clearSiteData"))
        #expect(ReloadMenuRows.shown(developerMode: true) == ReloadMenuRows.sections)
        #expect(ReloadMenuRows.shown(developerMode: false) == ReloadMenuRows.sections)
    }
}

/// Arc's Developer Mode ⌄ menu (ryansegal1, #1544, from Arc): Reload, Refresh (Ignore Cache), then Clear Cookies and
/// Refresh. Cra's starts with those rows, the cookies one first under them.
struct ReloadMenuArcRowsTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1544"))
    func developerModeMenuStartsWithArcsRows() {
        let rows = ReloadMenuRows.shown(developerMode: true)
        #expect(rows.first == ["reload", "hardReload"])
        #expect(rows.dropFirst().first?.first == "clearCookies")
    }
}

/// Arc words the menu's first two rows "Reload" and "Refresh (Ignore Cache)" (giladgd's Arc screenshot, #1733), where
/// the menu bar's names for them are "Refresh the Page" and "Force Refresh the Page". The other rows keep their names.
struct ReloadMenuArcTitlesTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func firstRowsReadAsArcsDo() {
        #expect(ReloadMenuRows.title("reload") == "Reload")
        #expect(ReloadMenuRows.title("hardReload") == "Refresh (Ignore Cache)")
        for id in ["clearCookies", "clearCache", "clearSiteData", "viewSource", "devTools"] {
            #expect(ReloadMenuRows.title(id) == nil)
        }
    }
}
