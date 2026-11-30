import XCTest

/// The page menu's Page Zoom stepper: the page shrinks or grows and is laid out again for the whole screen, as Safari's
/// and Arc Search's page zoom do.
final class PageZoomTests: BrowserTestCase {
    /// A page that writes the width it is laid out at ("W402") under its heading, kept up to date.
    static let measured: String = {
        let html = "<meta name=viewport content='width=device-width'><title>Measured</title>"
            + "<h1 style='font-family:-apple-system;padding:24px'>Measured</h1><p id=w>W0</p>"
            + "<script>setInterval(function(){document.getElementById('w').textContent='W'+window.innerWidth},100)</script>"
        return "data:text/html," + html.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    }()

    /// The width the page is laid out at, in CSS pixels, once it has held still for a moment.
    private func layoutWidth(file: StaticString = #filePath, line: UInt = #line) -> Double {
        sleep(2)
        let label = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'W'")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), "the page shows its width", file: file, line: line)
        return Double(label.label.dropFirst()) ?? 0
    }

    private func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        sleep(2)
    }

    /// Steps Page Zoom in the page menu, then puts the menu away with a drag downwards.
    private func zoom(steps: Int, up: Bool) {
        app.buttons["bar-menu"].tap()
        let host = app.staticTexts["menu-host"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        let button = app.buttons[up ? "menu-zoom-in" : "menu-zoom-out"]
        if !button.isHittable { app.buttons["menu-row-displayOptions"].tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        sleep(1)
        for _ in 0..<steps { button.tap() }
        keep("menu after zoom")
        host.swipeDown()
        XCTAssertFalse(host.waitForExistence(timeout: 2), "the menu is put away")
    }

    // promise: #1002
    /// Zoomed out to 50 %, the page is laid out at twice its width, so it still fills the screen. Before, the page kept
    /// its width and shrank into half the screen (on the iPhone Duo), or WebKit zoomed it back in and nothing changed.
    func testZoomingOutLaysThePageOutWider() {
        launch(["-CraOpenURL", Self.measured, "-CraSearch", "NO"])
        waitForPage("Measured")
        let full = layoutWidth()
        XCTAssertGreaterThan(full, 300)
        zoom(steps: 5, up: false)
        keep("zoomed out 50%")
        XCTAssertEqual(layoutWidth() / full, 2, accuracy: 0.1, "at 50 % the page is laid out at twice its width")
    }

    // promise: #1002
    /// Zoomed out, then turned sideways: the page is laid out again for the wider screen at the same zoom.
    func testAZoomedPageIsLaidOutAgainWhenTurned() {
        launch(["-CraOpenURL", Self.measured, "-CraSearch", "NO"])
        waitForPage("Measured")
        turn(.landscapeLeft)
        let wide = layoutWidth()
        turn(.portrait)
        let narrow = layoutWidth()
        // The closed iPhone Duo's screen doesn't turn: there only the zoom itself is checked.
        let turns = wide > narrow * 1.3

        zoom(steps: 5, up: false)
        XCTAssertEqual(layoutWidth() / narrow, 2, accuracy: 0.1, "at 50 % in portrait")
        guard turns else { return }
        turn(.landscapeLeft)
        defer { XCUIDevice.shared.orientation = .portrait }
        keep("turned after zoom")
        XCTAssertEqual(layoutWidth() / wide, 2, accuracy: 0.1, "at 50 % in landscape, laid out for the wider screen")
        turn(.portrait)
        XCTAssertEqual(layoutWidth() / narrow, 2, accuracy: 0.1, "and again in portrait")
    }
}
