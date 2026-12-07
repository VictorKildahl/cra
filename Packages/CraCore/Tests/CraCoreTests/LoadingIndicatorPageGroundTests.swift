import CraCore
import Testing

/// With the toolbar off the loading bar lies on the page. While a page loads it has no colour yet and the last one
/// stays on screen, so the bar took the Mac's appearance: on a light Mac a dark page's next load got dark ink on the
/// dark page (loading-bar-edge-to-edge, which passed only on a dark Mac; 7 Dec 2026). The tab's bar colour stands in:
/// the finished page's (#629), or for a page never shown Arc's white or, under dark websites, the canvas (#1024).
@Suite struct LoadingIndicatorPageGroundTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/548"))
    func aPageWithNoColourYetTakesTheTabsBarColour() {
        #expect(LoadingIndicator.pageGround(page: nil, tab: "121212") == .page("121212"))
        #expect(LoadingIndicator.lightInk(on: LoadingIndicator.pageGround(page: nil, tab: "121212"), themeDark: false, canvasDark: false),
                "light ink on a dark page that is loading again, on a light Mac")
        #expect(!LoadingIndicator.lightInk(on: LoadingIndicator.pageGround(page: nil, tab: "FFFFFF"), themeDark: false, canvasDark: true),
                "dark ink on a light tab's next load, on a dark Mac")
        // The page's own colour comes first; with neither, the Mac's appearance as before.
        #expect(LoadingIndicator.pageGround(page: "FAFAFA", tab: "121212") == .page("FAFAFA"))
        #expect(LoadingIndicator.pageGround(page: nil, tab: nil) == .page(nil))
    }
}
