import CraCore
import Testing

struct PageFirstClickTests {
    /// The click that brings Cra forward from behind another app only does that, as Arc's does: the page hears nothing.
    /// macOS makes Cra active before the click arrives, so it's the click made no later than that moment.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/947")) func theClickThatBringsCraForwardOnlyDoesThat() {
        #expect(!PageFirstClick.reachesPage(craIsActive: true, clickedAt: 100.00, activatedAt: 100.01, chromiumAnswer: true))
        #expect(!PageFirstClick.reachesPage(craIsActive: true, clickedAt: 100.03, activatedAt: 100.00, chromiumAnswer: true))
        #expect(!PageFirstClick.reachesPage(craIsActive: false, clickedAt: nil, activatedAt: nil, chromiumAnswer: true))
    }

    /// Inside Cra, Chromium's own answer stands: a click on the page right after the sidebar still reaches it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/947")) func insideCraChromiumDecides() {
        #expect(PageFirstClick.reachesPage(craIsActive: true, clickedAt: 105, activatedAt: 100, chromiumAnswer: true))
        #expect(PageFirstClick.reachesPage(craIsActive: true, clickedAt: 105, activatedAt: nil, chromiumAnswer: true))
        #expect(!PageFirstClick.reachesPage(craIsActive: true, clickedAt: 105, activatedAt: 100, chromiumAnswer: false))
    }

    /// A sidebar tab clicked while another app is in front: Arc 1.17x (offline copy, real clicks, 30 Nov 2026, Finder in
    /// front) only came forward, 6 clicks out of 6, and switched on the next click. Cra switched on most such clicks
    /// and not on others, as macOS made Cra active before or after handing the click over (#1015).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1015")) func aSidebarRowIgnoresTheClickThatBroughtCraForward() {
        #expect(PageFirstClick.broughtCraForward(craIsActive: false, clickedAt: 100, activatedAt: nil), "still in the background")
        #expect(PageFirstClick.broughtCraForward(craIsActive: true, clickedAt: 100.00, activatedAt: 100.01), "activated by it")
        #expect(PageFirstClick.broughtCraForward(craIsActive: true, clickedAt: 100.03, activatedAt: 100.00), "within the slack")
        #expect(!PageFirstClick.broughtCraForward(craIsActive: true, clickedAt: 105, activatedAt: 100), "the next click switches")
        #expect(!PageFirstClick.broughtCraForward(craIsActive: true, clickedAt: 105, activatedAt: nil))
    }

    /// Settings ▸ Tabs ▸ "Switch tabs from behind other apps" (#1015, Cra's own, off by default): the reporter wanted the
    /// click that brings Cra forward to open the tab too, every time. On, a row takes that click whether macOS made Cra
    /// active before or after handing it over (the row takes the first mouse, so it is handed over either way); off,
    /// Arc's rule above stands.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1015")) func switchingFromBehindIsASettingThatTakesEveryClick() {
        #expect(!PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: false), "off: Arc's, the click only brings Cra forward")
        #expect(PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: true), "on: handed over even before Cra is active")
        #expect(!PageFirstClick.sidebarRowTakesClick(broughtCraForward: true, switchFromBehind: false))
        #expect(PageFirstClick.sidebarRowTakesClick(broughtCraForward: true, switchFromBehind: true))
        #expect(PageFirstClick.sidebarRowTakesClick(broughtCraForward: false, switchFromBehind: false), "Cra in front: every click switches")
        #expect(PageFirstClick.sidebarRowTakesClick(broughtCraForward: false, switchFromBehind: true))
        #expect(!AppSettings().switchTabsFromBehind, "off by default, as Arc")
        #expect(UsageStats.reportedSettings.contains("switchTabsFromBehind"), "reported like every switch (Victor, 1 Dec 2026)")
    }

    /// A click on a sidebar row or favorite while a Peek (or another of Cra's windows) has the keys: the browser window
    /// isn't key, so AppKit asks the row whether it takes that click. It's an ordinary click inside Cra and opens the row,
    /// as in Arc, where the rows stay in reach of a Peek (#242). Since #1015 the row said no and the first click only made
    /// the window key (#1124). The click that brings Cra forward still only does that unless the setting is on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1124")) func aClickFromAPeekOpensTheRowFirstTime() {
        #expect(PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: false, broughtCraForward: false), "a Peek has the keys")
        #expect(PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: true, broughtCraForward: false))
        #expect(!PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: false, broughtCraForward: true), "Arc's, from behind")
        #expect(PageFirstClick.sidebarRowTakesFirstMouse(switchFromBehind: true, broughtCraForward: true))
        #expect(!PageFirstClick.broughtCraForward(craIsActive: true, clickedAt: 105, activatedAt: 100), "Cra in front, a Peek key")
    }

    /// The floating sidebar's click while another app is in front brings Cra forward and opens the row only with the
    /// setting on, as the docked sidebar's does; with Cra in front it is an ordinary click (#1070).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1070")) func theFloatingSidebarGoesAsTheDockedOne() {
        #expect(PageFirstClick.floatingSidebarClick(craIsActive: false, switchFromBehind: false) == (true, false))
        #expect(PageFirstClick.floatingSidebarClick(craIsActive: false, switchFromBehind: true) == (true, true))
        #expect(PageFirstClick.floatingSidebarClick(craIsActive: true, switchFromBehind: false) == (false, true))
        #expect(PageFirstClick.floatingSidebarClick(craIsActive: true, switchFromBehind: true) == (false, true))
    }
}
