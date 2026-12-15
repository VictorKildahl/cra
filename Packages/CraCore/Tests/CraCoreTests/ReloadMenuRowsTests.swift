import CraCore
import Testing

/// The reload menu (the ⌄ after ↻ and ↻'s right-click) lists Clear Site Data and Refresh only while the page's
/// site is in Developer Mode, under Arc's Clear Cookies and Clear Cache (Discussion #518).
struct ReloadMenuRowsTests {
    @Test("Clear Site Data and Refresh is a reload menu row only in Developer Mode",
          .bug("https://github.com/VictorKildahl/cra/discussions/518"))
    func siteDataRowOnlyInDeveloperMode() {
        #expect(ReloadMenuRows.shown(developerMode: true) == [
            ["reload", "hardReload"],
            ["clearCookies", "clearCache", "clearSiteData"],
            ["viewSource", "devTools"],
        ])
        #expect(ReloadMenuRows.shown(developerMode: false) == [
            ["reload", "hardReload"],
            ["clearCookies", "clearCache"],
            ["viewSource", "devTools"],
        ])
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
