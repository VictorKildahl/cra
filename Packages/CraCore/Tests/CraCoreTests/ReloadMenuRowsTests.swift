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
