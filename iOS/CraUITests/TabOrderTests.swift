import XCTest

/// The tab row's order: least to most recently picked, as in Arc Search.
final class TabOrderTests: BrowserTestCase {
    private func openTab(_ title: String) {
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(Self.page(title) + "\n")
        waitForPage(title)
    }

    /// The tabs in the row, by title, read with the row open.
    private func rowTitles() -> [String] {
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        return cards.allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }.map(\.label)
    }

    private func swipeAlongTheBarToTheOlderTab() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
    }

    private func swipeAlongTheBarToTheNewerTab() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.95)),
                    withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func flickUpFromTheTabButton() {
        let start = app.buttons["bar-tabs"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
    }

    /// A flick begun while the one before it is still settling must not leave that one's page
    /// card frozen over the screen: the bar stays reachable and the page answers.
    func testAFlickStartedWhileAnotherSettlesLeavesNoCardOverThePage() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        waitForPage("Second")
        let start = app.buttons["bar-tabs"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55))
        for _ in 0..<2 {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 5))
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5),
                      "a page card left over the screen would swallow the tap")
    }

    // promise: #647
    /// A tab picked from the row moves to its newest end, the right.
    func testAPickedTabMovesToTheEndOfTheRow() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["First", "Second", "Third"])
        // An older card is tucked behind the next one: only its left edge can be tapped.
        let second = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == 'Second'")).firstMatch
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("Second")
        sleep(1)
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["First", "Third", "Second"])
        keep("picked tab at the end")
    }

    // promise: #647
    /// A flick up on the tab button picks the tab in front in the button (since 29 Nov 2026; the
    /// tab looked at last before); it moves to the row's newest end like a card picked in the row.
    func testAFlickUpOnTheTabButtonMovesItsTabToTheEndOfTheRow() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Second")
        flickUpFromTheTabButton()
        waitForPage("First")
        flickUpFromTheTabButton()
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["Third", "First", "Second"])
    }

    /// A swipe along the bar walks the row without picking or reordering it. A flick from a page
    /// walked to goes to the tab in front in the button, which goes to the row's end with the page
    /// just before it, in front in the button (asked for on Nov 29).
    func testSwipingAlongTheBarLeavesTheTabStackAlone() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        openTab("Fourth")
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Third")
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Second")
        flickUpFromTheTabButton()
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["Third", "Fourth", "Second", "First"])
    }

    /// A flick along the bar quick enough to have gone its way before the swipe began, the swipe
    /// seeing nothing moved, still goes to the tab beside: it takes its whole way from where it
    /// touched down, at once as it lifts. Before, it went nowhere (1 in 6 of the bar's UI tests).
    func testAQuickFlickAlongTheBarStillGoesToTheTabBeside() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)),
                    withVelocity: XCUIGestureVelocity(rawValue: 20000), thenHoldForDuration: 0)
        waitForPage("First")
    }

    /// Along the bar the tabs go in the row's order, as the tab switcher shows them, both ways:
    /// back from the newest, then forward again to the tab next in the row, not to the one last
    /// looked at.
    func testSwipingAlongTheBarGoesInTheRowsOrder() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        openTab("Fourth")
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Third")
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Second")
        swipeAlongTheBarToTheNewerTab()
        waitForPage("Third")
        swipeAlongTheBarToTheNewerTab()
        waitForPage("Fourth")
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["First", "Second", "Third", "Fourth"])
    }

    /// How the tab button's cards last went to or from the row (`-CraTraceTabOpen YES`).
    private var tabStackTrace: String? { app.descendants(matching: .any)["tab-stack-trace"].value as? String }

    /// Waits for the tab stack's trace to read `value`, as it does once the cards have landed.
    private func waitForTabStackTrace(_ value: String) {
        let trace = app.descendants(matching: .any)["tab-stack-trace"]
        let landed = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: trace)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 10), .completed, "\(tabStackTrace ?? "none")")
    }

    /// Three tabs, the tab stack traced; `slowFlight`, the button's cards fly ten times slower.
    private func openThreeTabsTracingTheButton(slowFlight: Bool = false) {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceTabOpen", "YES"]
            + (slowFlight ? ["-CraSlowTabStackFlight", "YES"] : []))
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        sleep(1)
    }

    /// The page going one tab left, the tab behind in the button moves to its front card and the one before it, out
    /// of sight until now, comes into its back card from the left (asked for on Nov 29).
    func testGoingOneTabLeftMovesTheButtonsCardsAlong() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceTabOpen", "YES"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        openTab("Fourth")
        sleep(1)
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Third")
        XCTAssertEqual(tabStackTrace, "front from behind, back from the left")
    }

    /// Swiped along the bar to the newer tab, the page left is the tab to its left: it flies into the tab button's
    /// front card, which the card there made way for (asked for on Nov 29).
    func testSwipingToTheNewerTabFliesThePageIntoTheTabButton() {
        openThreeTabsTracingTheButton()
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Second")
        swipeAlongTheBarToTheNewerTab()
        waitForPage("Third")
        XCTAssertEqual(tabStackTrace, "page into the button")
    }

    /// Opened from the tab button, the two tabs it previews fly out of its cards to their places in the row
    /// (asked for on Nov 29), each in the row's own layering: under the tab to its right, not over it.
    func testOpeningTheRowFromTheButtonFliesItsTwoCardsOut() {
        openThreeTabsTracingTheButton()
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["First", "Second", "Third"])
        waitForTabStackTrace("2 out of the button, each under the cards to its right, landed on their cards")
    }

    /// The row dragged while the button's cards are still flying out, each lands on its card where the drag has
    /// taken it, not where the card was when the row opened (Greptile on #967).
    func testCardsFlyingOutOfTheButtonFollowTheRowDraggedUnderThem() {
        openThreeTabsTracingTheButton(slowFlight: true)
        app.buttons["bar-tabs"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
        waitForTabStackTrace("2 out of the button, each under the cards to its right, landed on their cards")
    }

    /// Closed on the newest tab, which stays where it is, the two before it fly back into the tab button.
    func testClosingTheRowOnTheNewestTabFliesTheTwoBeforeItIntoTheButton() {
        openThreeTabsTracingTheButton()
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["First", "Second", "Third"])
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == 'Third'")).firstMatch.tap()
        waitForPage("Third")
        XCTAssertEqual(tabStackTrace, "2 into the button")
    }

    /// Closed on an older tab, which goes to the row's end, the button has its new preview at once and rises from the
    /// screen's bottom edge instead.
    func testPickingAnOlderTabRaisesTheTabButton() {
        openThreeTabsTracingTheButton()
        app.buttons["bar-tabs"].tap()
        XCTAssertEqual(rowTitles(), ["First", "Second", "Third"])
        let second = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == 'Second'")).firstMatch
        second.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("Second")
        XCTAssertEqual(tabStackTrace, "button rises")
    }

    // promise: #647
    /// A popup from a tab further back, swiped away on its first page, hands the screen back to
    /// that tab instead of the row's last one. The source tab is reached along the bar, which
    /// keeps the row's order, so the popup's opener stays at the front of the row.
    func testSwipingAPopupAwayReturnsToItsOpener() {
        let source = (ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765") + "/source"
        launch(["-CraOpenURL", source, "-CraSearch", "NO"])
        waitForPage("Popup Source")
        openTab("Second")
        openTab("Third")
        swipeAlongTheBarToTheOlderTab()
        swipeAlongTheBarToTheOlderTab()
        waitForPage("Popup Source")

        let open = app.webViews.buttons["Open blank popup"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        waitForPage("Blank Popup")
        // Back on the popup's first page puts it in the archive.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        waitForPage("Popup Source")
        keep("back on the opener")
    }
}
