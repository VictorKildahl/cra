import CraCore
import Testing

/// Cra opened again while it runs (its Dock icon, Raycast, `open -a Cra`).
struct ReopenWindowTests {
    /// A Little Window was in front before switching away: macOS puts it back in front with the keyboard as Cra comes
    /// forward, and the reopen event keeps it in front instead of raising the browser window over it.
    @Test func theWindowWithTheKeyboardStaysInFront() {
        #expect(ReopenWindow.on(craWindowOnScreen: true, craWindowHasKeyboard: true) == .keyWindow)
    }

    /// A Raycast hotkey brought Cra forward (its menu bar showed) with none of its windows in front or holding the
    /// keyboard: the front one of Cra's windows comes forward, as before 1.0. It left the windows as they were.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1789"))
    func withNoWindowHoldingTheKeyboardTheFrontOneComesForward() {
        #expect(ReopenWindow.on(craWindowOnScreen: true, craWindowHasKeyboard: false) == .frontWindow)
    }

    /// Nothing of Cra's on screen (the last browser window closed, Cra in the menu bar, every window minimized): the
    /// browser window comes back, as before.
    @Test func withNothingOnScreenTheBrowserWindowComesBack() {
        #expect(ReopenWindow.on(craWindowOnScreen: false, craWindowHasKeyboard: false) == .browserWindow)
        #expect(ReopenWindow.on(craWindowOnScreen: false, craWindowHasKeyboard: true) == .browserWindow)
    }
}
