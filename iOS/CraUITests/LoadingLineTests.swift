import XCTest

/// The thin glowing line along the bottom bar's top edge while the page on screen loads, as in Arc Search.
final class LoadingLineTests: BrowserTestCase {
    private var base: String { ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765" }

    /// A page that takes four seconds to answer: the line is on the bar's top edge, at least 20 pt long and blue, until
    /// the page has loaded; then it runs out once and fades, and is gone. The trace says `runs 2` when the update that
    /// ends a load started the run to the full width again mid-way, easing in a second time.
    func testALoadingPageShowsTheLineOnTheBarUntilItHasLoaded() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceLoadingLine", "YES"])
        waitForPage("First")
        let line = app.otherElements["loading-line"]
        waitForValue("hidden 0", of: line)
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(base + "/slow-gold\n")
        // Under way: the server is still sleeping on its answer.
        let loading = NSPredicate { _, _ in
            let value = line.value as? String ?? ""
            return value.hasPrefix("loading ") && (Int(value.dropFirst("loading ".count)) ?? 0) >= 20
        }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: loading, evaluatedWith: nil)], timeout: 3), .completed,
                       "the line is out while the page loads: \(line.value as? String ?? "nothing")")
        // Its tail, at the screen's left edge on the bar's top: violet-blue, not the bar's grey. A new tab's page is
        // under its cover for up to 1.5 s (`MobileSheetLeave.coverLongestHold`), bar and all; the page answers at 4 s.
        var tail = (r: 0, g: 0, b: 0)
        let blue = NSPredicate { _, _ in
            guard let shot = self.capture()?.image else { return false }
            tail = self.colour(shot, at: CGPoint(x: 6, y: line.frame.midY))
            return tail.b > 180 && tail.b > tail.g + 40
        }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: blue, evaluatedWith: nil)], timeout: 3), .completed,
                       "the line's colour at its tail: \(tail)")
        keep("loading line")
        waitForPage("Slow Gold")
        waitForValue("hidden 0", of: line)
    }

    /// The phone turned on its side while a page loads: the line keeps its share of the bar, now wider, rather than the
    /// width it had upright until the load moves on. The trace says `stale` when it is laid out for another width.
    func testTheLineFollowsTheBarWhenThePhoneTurnsWhileThePageLoads() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceLoadingLine", "YES"])
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        waitForPage("First")
        let line = app.otherElements["loading-line"]
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(base + "/slow-gold\n")
        let loading = NSPredicate { _, _ in (line.value as? String ?? "").hasPrefix("loading ") }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: loading, evaluatedWith: nil)], timeout: 3), .completed)
        // Turned while the server still sleeps on its answer (4 s), so the load's progress doesn't move on meanwhile.
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        let value = line.value as? String ?? ""
        XCTAssertTrue(value.hasPrefix("loading "), "still loading: \(value)")
        XCTAssertFalse(value.contains("stale"), "laid out for the turned bar: \(value)")
    }

    /// The line keeps to the top edge of what has the bar's place: the address drawer opened over a loading page carries
    /// it up, and there it spans only the flat part between the drawer's rounded corners.
    func testTheLineRidesTheAddressDrawersFlatTopEdge() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceLoadingLine", "YES"])
        waitForPage("First")
        let line = app.otherElements["loading-line"]
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(base + "/slow-gold\n")
        let loading = NSPredicate { _, _ in (line.value as? String ?? "").hasPrefix("loading ") }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: loading, evaluatedWith: nil)], timeout: 3), .completed)
        // Past the new page's cover (`MobileSheetLeave.coverLongestHold`); the page answers at 4 s.
        sleep(2)
        let onBar = line.frame, screen = app.windows.firstMatch.frame
        XCTAssertEqual(onBar.width, screen.width, accuracy: 1, "the bar's square edge: all of it")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        sleep(1)
        keep("loading line on the address drawer")
        XCTAssertLessThan(line.frame.midY, onBar.midY - 100, "up with the drawer's top edge")
        XCTAssertEqual(line.frame.width, screen.width - 2 * 38 * 1.528, accuracy: 2, "between the rounded corners")
    }

    /// The page menu grown out of the bar carries the line up on its top edge, and Reload, which closes it, brings the
    /// line down with it onto the bar, keeping to the menu's edge on every frame of the way.
    func testTheLineRidesThePageMenuUpAndDownAgainOnReload() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceLoadingLine", "YES"])
        waitForPage("First")
        let line = app.otherElements["loading-line"]
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(base + "/slow-gold\n")
        let loading = NSPredicate { _, _ in (line.value as? String ?? "").hasPrefix("loading ") }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: loading, evaluatedWith: nil)], timeout: 3), .completed)
        sleep(2)
        let onBar = line.frame
        app.buttons["bar-menu"].tap()
        let reload = app.buttons["menu-reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 5))
        sleep(1)
        keep("loading line on the page menu")
        XCTAssertLessThan(line.frame.midY, onBar.midY - 100, "up with the menu's top edge")
        XCTAssertLessThan(line.frame.width, onBar.width - 100, "between its rounded corners")
        reload.tap()
        sleep(1)
        XCTAssertEqual(line.frame.midY, onBar.midY, accuracy: 1, "back down on the bar")
        XCTAssertEqual(line.frame.width, onBar.width, accuracy: 1)
        // XCUITest looks only once the menu has settled: the trace has where the line was on every frame of its way.
        XCTAssertFalse((line.value as? String ?? "").contains("drift"), "kept to the menu's edge: \(line.value ?? "")")
    }
}
