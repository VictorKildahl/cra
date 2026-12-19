import Foundation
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

    /// Cra in use with another of its windows taking the keyboard (Settings): a click anywhere in the floating sidebar,
    /// its empty space too, brings its browser window back into use, as in Arc. The window stayed grey and the sidebar
    /// opaque until a click on the page or on the sidebar's search.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1978"))
    func aClickWhileAnotherWindowHasTheKeyboardFocusesTheWindow() {
        #expect(FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: true, onTrafficLights: false, browserInUse: false))
        #expect(!FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: true, onTrafficLights: false, browserInUse: true))
        #expect(!FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: true, onTrafficLights: true, browserInUse: false))
        #expect(!FloatingSidebarClick.focusesBrowserWindow(isMouseDown: false, craIsActive: true, onTrafficLights: false, browserInUse: false))
    }

    /// In use: the keyboard is in the browser window or in a window hanging from it (the sidebar's panel, a Peek, a
    /// menu from the sidebar), or in none of Cra's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1978"))
    func whatCountsAsTheWindowInUse() {
        let browser = NSObject(), settings = NSObject()
        #expect(FloatingSidebarClick.browserInUse(keyWindowRoot: nil, browser: browser))
        #expect(FloatingSidebarClick.browserInUse(keyWindowRoot: browser, browser: browser))
        #expect(!FloatingSidebarClick.browserInUse(keyWindowRoot: settings, browser: browser))
    }
}
