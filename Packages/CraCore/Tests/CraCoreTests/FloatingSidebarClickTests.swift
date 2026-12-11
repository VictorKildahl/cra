import Testing
@testable import CraCore

@Suite struct FloatingSidebarClickTests {
    /// A click (or a right-click for a menu) in the floating sidebar of a window in the background brings it into
    /// use, as in Arc; Cra left it unfocused however often it came.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1491"))
    func aClickInTheBackgroundFocusesTheWindow() {
        #expect(FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: false, onTrafficLights: false))
    }

    /// Already in use, moves and key presses, and the traffic lights (macOS acts on a background window's lights
    /// without bringing the app forward) leave it as it is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1491"))
    func onlyAPressInTheBackgroundAwayFromTheLights() {
        #expect(!FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: true, onTrafficLights: false))
        #expect(!FloatingSidebarClick.focusesBrowserWindow(isMouseDown: false, craIsActive: false, onTrafficLights: false))
        #expect(!FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: false, onTrafficLights: true))
    }
}
