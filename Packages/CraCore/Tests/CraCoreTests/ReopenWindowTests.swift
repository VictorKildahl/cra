import CraCore
import Testing

/// Cra opened again while it runs (its Dock icon, Raycast, `open -a Cra`).
struct ReopenWindowTests {
    /// A Little Window was in front before switching away: opening Cra again brings it back, not the browser window
    /// over it.
    @Test func theWindowUsedLastStaysInFront() {
        #expect(ReopenWindow.on(lastUsedOnScreen: true) == .lastUsed)
    }

    /// Nothing of Cra's on screen (the last browser window closed, Cra in the menu bar, the window minimized): the
    /// browser window comes back, as before.
    @Test func withNothingOnScreenTheBrowserWindowComesBack() {
        #expect(ReopenWindow.on(lastUsedOnScreen: false) == .browserWindow)
    }
}
