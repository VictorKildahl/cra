import CraCore
import Testing

/// What a Little Window's green button does (#1849).
struct LittleWindowGreenButtonTests {
    /// With the browser window "Open in <space>" uses in full screen, the green button moves the page there, as Little
    /// Arc's does into a full-screen Arc window (Cleedek's recording of Arc, 18 Dec 2026). Otherwise it zooms the Little
    /// Window (Arc 1.177.0, little-window-green-button-zooms); a Peek's, or a window without a page, zooms.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1849"))
    func theGreenButtonMovesThePageIntoAFullScreenBrowserWindow() {
        #expect(LittleWindowGreenButton.movesPage(hasPage: true, isPeek: false, browserWindowInFullScreen: true))
        #expect(!LittleWindowGreenButton.movesPage(hasPage: true, isPeek: false, browserWindowInFullScreen: false))
        #expect(!LittleWindowGreenButton.movesPage(hasPage: true, isPeek: true, browserWindowInFullScreen: true))
        #expect(!LittleWindowGreenButton.movesPage(hasPage: false, isPeek: false, browserWindowInFullScreen: true))
    }
}
