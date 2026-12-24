import XCTest

/// Cra opens and answers taps when the services it asks as it starts never answer. On an iPad mini 6 it stopped at its
/// first picture, the empty home screen, and no button did anything.
final class LaunchFreezeTests: BrowserTestCase {
    // promise: #2479
    func testTheWelcomeComesUpWhenServicesNeverAnswer() {
        launch(["-CraHangServices", "YES", "-CraOnboarding", "YES"])
        let next = app.buttons["onboarding-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 15), "the welcome shows")
        keep("welcome with nothing answering")
        next.tap()
        XCTAssertTrue(app.staticTexts["Protect your privacy"].waitForExistence(timeout: 5), "Next goes on")
    }

    // promise: #2479
    func testSearchTakesTextWhenServicesNeverAnswer() {
        launch(["-CraHangServices", "YES", "-CraFakeShare", "https://saved.invalid/page"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the search sheet comes up")
        field.tap()
        field.typeText("hello")
        keep("search with nothing answering")
        XCTAssertEqual(field.value as? String, "hello")
    }
}
