import XCTest

/// The thin glowing line along the bottom bar's top edge while the page on screen loads, as in Arc Search.
final class LoadingLineTests: BrowserTestCase {
    private var base: String { ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765" }

    /// Waits for the line to be where `holds` says, as it settles after a turn or a drawer's move, rather than for a set
    /// time: what the line's trace and frame are when it never gets there go in the failure.
    private func waitForLine(_ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath,
                             line: UInt = #line, _ holds: @escaping (XCUIElement) -> Bool) {
        let element = app.otherElements["loading-line"]
        let met = NSPredicate { _, _ in holds(element) }
        let waited = XCTWaiter().wait(for: [expectation(for: met, evaluatedWith: nil)], timeout: timeout)
        XCTAssertEqual(waited, .completed, "\(what): \(element.value as? String ?? "nothing") at \(element.frame)",
                       file: file, line: line)
    }

    /// Waits for the line to lie along the whole bar's top edge, past the cover a new tab's page has for up to 1.5 s
    /// (`MobileSheetLeave.coverLongestHold`), bar and all, and the address sheet's leave: its frame there.
    private func waitForLineOnTheBar(file: StaticString = #filePath, line: UInt = #line) -> CGRect {
        let pill = app.buttons["bar-search"], screen = app.windows.firstMatch.frame
        waitForLine("on the bar's top edge, all of it", file: file, line: line) { line in
            pill.isHittable && abs(line.frame.width - screen.width) < 1 && line.frame.midY < pill.frame.minY
                && pill.frame.minY - line.frame.midY < 30
        }
        return app.otherElements["loading-line"].frame
    }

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
        let window = app.windows.firstMatch
        waitForLine("across the turned bar") { line in
            window.frame.width > window.frame.height && abs(line.frame.width - window.frame.width) < 1
        }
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
        field.typeText(base + "/slow-gold?seconds=12\n")
        let loading = NSPredicate { _, _ in (line.value as? String ?? "").hasPrefix("loading ") }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: loading, evaluatedWith: nil)], timeout: 3), .completed)
        // The bar's square edge: all of it. The page answers at 12 s: getting here and up takes XCUITest 5 or more.
        let onBar = waitForLineOnTheBar(), screen = app.windows.firstMatch.frame
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        waitForLine("up with the drawer's top edge, between its rounded corners") { line in
            line.frame.midY < onBar.midY - 100 && abs(line.frame.width - (screen.width - 2 * 38 * 1.528)) < 2
        }
        keep("loading line on the address drawer")
        XCTAssertTrue((line.value as? String ?? "").hasPrefix("loading "), "still loading: \(line.value ?? "")")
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
        let onBar = waitForLineOnTheBar()
        app.buttons["bar-menu"].tap()
        let reload = app.buttons["menu-reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 5))
        waitForLine("up with the menu's top edge, between its rounded corners") { line in
            line.frame.midY < onBar.midY - 100 && line.frame.width < onBar.width - 100
        }
        keep("loading line on the page menu")
        reload.tap()
        waitForLine("back down on the bar, all of it") { line in
            abs(line.frame.midY - onBar.midY) < 1 && abs(line.frame.width - onBar.width) < 1
        }
        // XCUITest looks only once the menu has settled: the trace has where the line was on every frame of its way.
        XCTAssertFalse((line.value as? String ?? "").contains("drift"), "kept to the menu's edge: \(line.value ?? "")")
    }
}
