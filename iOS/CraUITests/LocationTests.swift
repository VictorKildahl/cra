import CoreLocation
import XCTest

/// A page's `navigator.geolocation`.
final class LocationTests: BrowserTestCase {
    // promise: #1241
    /// A page that asks for the location gets iOS's prompt, then its answer. Without the app's
    /// location usage description iOS never let WebKit ask: no prompt, and the page waited for good.
    func testAPageThatAsksForTheLocationGetsAnAnswer() {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 55.676, longitude: 12.568))
        // An earlier run's answer would stand: iOS asks afresh.
        app.resetAuthorizationStatus(for: .location)
        launch(["-CraOpenURL", fixtureBase + "/location", "-CraSearch", "NO"])
        waitForPage("Location Fixture")
        app.webViews.buttons["Use my location"].tap()
        // iOS asks for Cra (in SpringBoard), then WebKit may ask for the site (in the app).
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var answered = 0
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !app.webViews.staticTexts["Location position"].exists {
            for host in [springboard, app!] {
                let alert = host.alerts.firstMatch
                guard alert.exists else { continue }
                keep("location prompt \(answered + 1)")
                let allow = alert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
                XCTAssertTrue(allow.exists, "the prompt offers Allow: \(alert.buttons.allElementsBoundByIndex.map(\.label))")
                allow.tap()
                answered += 1
            }
            usleep(300_000)
        }
        XCTAssertGreaterThan(answered, 0, "iOS asked for the location")
        XCTAssertTrue(app.webViews.staticTexts["Location position"].waitForExistence(timeout: 10), "the page got a position")
    }
}
