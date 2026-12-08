import XCTest

/// App Settings ▸ Dark Websites (Discussion #751, not in Arc Search): while the iPhone is dark, a page with only a
/// light look is drawn dark; a page with a dark look of its own keeps it. The decision is `MobileDarkWebsites` in
/// CraCore; these check the switch reaches the page and what the screen shows.
final class DarkWebsitesTests: BrowserTestCase {
    /// A white page, the middle of it well clear of its heading and the bar.
    private static let lightPage = "data:text/html,<meta name=viewport content=width=device-width><title>Light</title>"
        + "<body style=background:white;color:black><h1 style=font-family:-apple-system;padding:24px>Light</h1>"

    /// The middle of the screen's brightness, 0 to 255.
    private func middleBrightness() -> Int {
        let c = screenColour(x: 0.5, y: 0.5)
        return (c.r + c.g + c.b) / 3
    }

    private func waitForBrightness(_ test: (Int) -> Bool, _ message: String) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !test(middleBrightness()) { usleep(200_000) }
        XCTAssertTrue(test(middleBrightness()), "\(message): \(screenColour(x: 0.5, y: 0.5))")
    }

    /// Off, a white page stays white in dark mode, as in Safari. Switched on it turns dark at once, and back off white.
    func testTheSwitchDarkensALightPageWhileTheIPhoneIsDark() {
        launch(["-CraOpenURL", Self.lightPage, "-CraSearch", "NO", "-CraAppearance", "dark"])
        waitForPage("Light")
        waitForBrightness({ $0 > 200 }, "off, the white page stays white")

        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        let toggle = app.switches["setting-dark-websites"]
        scrollUntilHittable(toggle)
        XCTAssertEqual(toggle.value as? String, "0", "off until switched on")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        keep("dark-websites-switch")
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        waitForPage("Light")
        waitForBrightness({ $0 < 40 }, "on, the white page is drawn dark")
        keep("dark-websites-on")

        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        scrollUntilHittable(toggle)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        waitForBrightness({ $0 > 200 }, "switched off, the page is white again")
    }

    /// A page with a dark look of its own keeps its colour, and in light mode a light page stays light.
    func testAPageWithItsOwnDarkLookKeepsItAndLightModeChangesNothing() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try #"{"hasSeenOnboarding": true, "darkWebsites": true}"#
            .write(to: data.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let own = "data:text/html,<meta name=viewport content=width=device-width><meta name=color-scheme content=light,dark>"
            + "<title>Own</title><style>:root{color-scheme:light dark}body{background:white}"
            + "@media (prefers-color-scheme:dark){body{background:rgb(30,58,95)}}</style>"
            + "<h1 style=font-family:-apple-system;padding:24px>Own</h1>"
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", own, "-CraSearch", "NO", "-CraAppearance", "dark"]
        app.launch()
        waitForPage("Own")
        sleep(2)
        let c = screenColour(x: 0.5, y: 0.5)
        XCTAssertTrue(abs(c.r - 30) <= 4 && abs(c.g - 58) <= 4 && abs(c.b - 95) <= 4, "the page's own navy, not turned round: \(c)")
        keep("dark-websites-own")

        app.terminate()
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.lightPage, "-CraSearch", "NO", "-CraAppearance", "light"]
        app.launch()
        waitForPage("Light")
        sleep(2)
        XCTAssertGreaterThan(middleBrightness(), 200, "in light mode the white page stays white")
    }
}
