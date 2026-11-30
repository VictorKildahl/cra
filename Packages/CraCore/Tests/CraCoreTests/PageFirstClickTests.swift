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
}
