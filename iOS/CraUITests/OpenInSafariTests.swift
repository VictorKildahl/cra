import XCTest

/// The share sheet's Open in Safari with Cra as the default browser. iOS's own (Safari's action extension) hands the
/// plain address to the default browser, so it came back to Cra as a new tab (#2246). The page is the fixture server's
/// HTTPS one (CertificateTests), since Cra's action stands in for iOS's on https pages.
final class OpenInSafariTests: BrowserTestCase {
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

    private var untrusted: String {
        (ProcessInfo.processInfo.environment["CRA_UNTRUSTED_TEST_URL"] ?? "https://127.0.0.1:18766/untrusted")
            .replacingOccurrences(of: "127.0.0.1", with: "cra.localhost")
    }

    /// Settings ▸ Apps ▸ Default Apps ▸ Browser App ▸ `browser` (iOS 18.2's path), and checks it took.
    private func makeDefaultBrowser(_ browser: String) {
        settings.terminate()
        settings.launch()
        // Settings can come back on the page it was last on: go back to its root first.
        let back = settings.navigationBars.buttons["BackButton"]
        for _ in 0..<5 where back.waitForExistence(timeout: 1) { back.tap() }
        for row in ["Apps", "Default Apps", "Browser App", browser] {
            let item = settings.descendants(matching: .any).matching(NSPredicate(format: "label == %@", row)).firstMatch
            for _ in 0..<6 where !item.waitForExistence(timeout: 3) || !item.isHittable { settings.swipeUp() }
            XCTAssertTrue(item.exists, "Settings has no \(row)")
            item.tap()
            if row == browser {
                let chosen = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: item)
                wait(for: [chosen], timeout: 5)
            }
        }
        settings.terminate()
    }

    // promise: #2246
    func testOpenInSafariOpensSafariWhenCraIsTheDefaultBrowser() {
        // The simulator keeps its default browser between runs: give it back to Safari, whatever fails after this.
        addTeardownBlock { [self] in
            safari.terminate()
            makeDefaultBrowser("Safari")
        }
        makeDefaultBrowser("Cra")
        safari.terminate()
        launch(["-CraOpenURL", untrusted, "-CraSearch", "NO"])
        let warning = app.alerts["This connection is not private"]
        XCTAssertTrue(warning.waitForExistence(timeout: 20))
        warning.buttons["Continue Anyway"].tap()
        waitForPage("Untrusted Fixture")
        app.buttons["bar-menu"].tap()
        app.buttons["menu-tile-share"].tap()
        let open = app.cells.matching(NSPredicate(format: "label == %@", "Open in Safari"))
        XCTAssertTrue(open.firstMatch.waitForExistence(timeout: 8), "the share sheet has no Open in Safari")
        XCTAssertEqual(open.count, 1, "iOS's Open in Safari is still in the sheet beside Cra's")
        open.firstMatch.tap()
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "Open in Safari didn't open Safari")
        keep("open-in-safari")
    }
}
