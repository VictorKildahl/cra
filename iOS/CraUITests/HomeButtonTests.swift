import XCTest

/// A screen with a Home button has no strip free under the bar, as an iPad 9 or an iPhone SE.
final class HomeButtonTests: BrowserTestCase {
    // promise: #2706
    /// The bar's buttons are whole on the screen, over the start page and over a page, upright and on its side.
    func testTheBarsButtonsAreWholeOnAScreenWithAHomeButton() {
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        for (place, buttons) in [("start page", ["bar-spaces", "bar-search", "bar-settings"]), ("page", ["bar-tabs", "bar-search", "bar-menu"])] {
            if place == "page" {
                launch(["-CraOpenURL", Self.page("Start"), "-CraSearch", "NO", "-CraHomeButton", "YES"])
                waitForPage("Start")
            } else {
                launch(["-CraHomeButton", "YES"])
                // The search sheet comes up first; put away, it leaves the start page.
                let field = app.textFields["search-field"]
                XCTAssertTrue(field.waitForExistence(timeout: 10))
                let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .fast, thenHoldForDuration: 0)
            }
            for side in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = side
                XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 20))
                sleep(2)
                keep("home button \(place) \(side == .portrait ? "upright" : "on its side")")
                for name in buttons {
                    let button = app.buttons[name].frame
                    XCTAssertGreaterThan(button.height, 20, "\(name) over the \(place)")
                    XCTAssertLessThanOrEqual(button.maxY, app.frame.maxY - 4, "\(name) over the \(place) is whole: \(button)")
                }
            }
        }
    }
}
