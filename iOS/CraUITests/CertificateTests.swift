import XCTest

/// A page whose certificate can't be verified. `scripts/ios.sh test` serves one from
/// `iOS/Tests/popup_server.py` over HTTPS on loopback, with a self-signed certificate made for the
/// run, and passes its address as CRA_UNTRUSTED_TEST_URL; run by hand, start the server yourself
/// with `--tls-cert`/`--tls-key` (it then listens on port 18766).
final class CertificateTests: BrowserTestCase {
    /// The fixture by a domain name: App Transport Security lets IP addresses through, so only a
    /// dotted name is treated as a real site is. `cra.localhost` resolves to the loopback.
    private var untrusted: String {
        (ProcessInfo.processInfo.environment["CRA_UNTRUSTED_TEST_URL"] ?? "https://127.0.0.1:18766/untrusted")
            .replacingOccurrences(of: "127.0.0.1", with: "cra.localhost")
    }

    private var warning: XCUIElement { app.alerts["This connection is not private"] }

    private func openUntrusted() {
        launch(["-CraOpenURL", untrusted, "-CraSearch", "NO"])
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "the warning never showed")
        XCTAssertFalse(app.webViews.staticTexts["Untrusted Fixture"].exists, "the page loaded before the user chose")
        keep("certificate-warning")
    }

    // promise: #1191
    func testTypedHostWithPortOpensOverHTTPS() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(untrusted.replacingOccurrences(of: "https://", with: "") + "\n")
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "the typed host and port never opened over HTTPS")
        keep("typed-host-port-certificate-warning")
    }

    // promise: #1191
    func testTypedHostWithPortAndQueryOpensOverHTTPS() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        var components = URLComponents(string: untrusted)!
        components.scheme = nil
        components.path = ""
        components.query = "q=1"
        let typed = String(components.string!.dropFirst(2))
        field.typeText(typed + "\n")
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "the typed host, port and query never opened over HTTPS")
        keep("typed-host-port-query-certificate-warning")
    }

    // promise: #569
    /// Continue Anyway opens the page, and the warning stays gone. It used to come straight back:
    /// App Transport Security applied to the web view and refuses a certificate it can't verify,
    /// whatever the navigation delegate answers, so the reload failed the same way. Fails without
    /// `NSAllowsArbitraryLoadsInWebContent` in iOS/Support/Info.plist (#568 added it).
    func testContinueAnywayOpensThePageAndTheWarningStaysGone() {
        openUntrusted()
        warning.buttons["Continue Anyway"].tap()
        waitForPage("Untrusted Fixture")
        XCTAssertFalse(warning.waitForExistence(timeout: 5), "the warning came back after Continue Anyway")
        XCTAssertTrue(app.webViews.staticTexts["Untrusted Fixture"].exists)
        keep("certificate-continued")
    }

    // promise: #1210
    /// Continue Anyway in a private tab trusts the site in that tab only: the same page in a normal tab warns again.
    /// The exception was one list for the whole app, so a normal tab then loaded the page with no warning.
    func testContinueAnywayInAPrivateTabLeavesNormalTabsWarning() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText(untrusted + "\n")
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "the private tab's warning never showed")
        warning.buttons["Continue Anyway"].tap()
        waitForPage("Untrusted Fixture")
        XCTAssertTrue(app.staticTexts["incognito-band"].waitForExistence(timeout: 3))
        keep("certificate-continued-private")

        // Back on the normal tab, the same page warns.
        app.buttons["bar-tabs"].tap()
        let first = app.buttons.matching(NSPredicate(format: "label == 'First'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        waitForStillFrame(first)
        first.tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        waitForValue("Off", of: app.buttons["search-incognito"])
        field.typeText(untrusted + "\n")
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "a normal tab loaded the page the private tab went on to, with no warning")
        XCTAssertFalse(app.staticTexts["incognito-band"].exists, "the page opened in a normal tab")
        keep("certificate-warning-normal-after-private")
    }

    // promise: #569
    /// Go Back closes the warning, it stays closed, and the page is not loaded.
    func testGoBackClosesTheWarningAndLeavesThePageUnloaded() {
        openUntrusted()
        warning.buttons["Go Back"].tap()
        XCTAssertFalse(warning.waitForExistence(timeout: 5), "the warning came back after Go Back")
        XCTAssertFalse(app.webViews.staticTexts["Untrusted Fixture"].exists, "Go Back loaded the page anyway")
    }

    // promise: #1248
    func testTypedLocalhostPrefixedHostOpensOverHTTPS() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let typed = untrusted.replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "cra.localhost", with: "localhost.cra.localhost")
        field.typeText(typed + "\n")
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "the localhost-prefixed host never opened over HTTPS")
        keep("typed-localhost-prefixed-host-certificate-warning")
    }

}
