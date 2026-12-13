import CraCore
import Testing

/// Cra opened again while it runs (its Dock icon, Raycast, `open -a Cra`).
struct ReopenWindowTests {
    /// A Little Window was in front before switching away: macOS puts it back in front as Cra comes forward, and the
    /// reopen event leaves it there instead of raising the browser window over it.
    @Test func aWindowOnScreenStaysAsMacOSPutIt() {
        #expect(ReopenWindow.on(craWindowOnScreen: true) == .leaveAsIs)
    }

    /// Nothing of Cra's on screen (the last browser window closed, Cra in the menu bar, every window minimized): the
    /// browser window comes back, as before.
    @Test func withNothingOnScreenTheBrowserWindowComesBack() {
        #expect(ReopenWindow.on(craWindowOnScreen: false) == .browserWindow)
    }
}
