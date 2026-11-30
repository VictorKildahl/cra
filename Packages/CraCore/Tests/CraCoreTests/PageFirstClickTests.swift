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
}
