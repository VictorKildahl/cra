import CraCore
import Testing

/// The command bar's and a folder preview's material (#2286): drawn in the browser window it blurs the page under it,
/// not the desktop behind the window.
struct OverlayGroundTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2286"))
    func anOverlayDrawnInTheBrowserWindowBlursThePageNotTheDesktop() {
        #expect(OverlayGround.material(drawnInWindow: true) == .withinWindow)
        #expect(OverlayGround.material(drawnInWindow: false) == .behindWindow, "a window of its own has the browser window behind it")
    }
}
