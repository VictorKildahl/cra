import CraCore
import XCTest

/// The iPhone Duo's rail (#1682): where iOS reports the status column as a safe area down one side, Cra's controls
/// stand in a rail beside it and the page is laid out on the rest, so the column's camera and clock no longer cover
/// the page's top. Run on any iPhone: `-CraFakeSideColumn` adds the closed Duo's 84 pt column as a right safe area
/// (the Duo's own runtime is a download of its own, docs/ios.md).
final class SideRailTests: BrowserTestCase {
    private static let column: CGFloat = 84
    private static var isDuo: Bool { ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" }
    /// The closed Duo's column: its own on the Duo, else the fake one.
    private static var columnArguments: [String] { isDuo ? [] : ["-CraFakeSideColumn", "\(Int(column))"] }

    private static func page(_ title: String) -> String {
        "data:text/html,<meta/name=viewport/content=width=device-width><title>\(title)</title>"
            + "<body/style=margin:0><div/style=display:flex;justify-content:flex-end><button/style=font-size:20px>New</button></div>"
            + "<h1>\(title)</h1><div/style=height:3000px></div>"
    }

    // promise: #1926
    /// The new tab sheet's suggestions keep to the left of the column, as its search field does: they ran across the
    /// whole width, their ends under the column's clock and a live activity (adam-fox, public TestFlight 3954). The
    /// address never loads (`.invalid`), so no network.
    func testTheSearchSheetsSuggestionsKeepClearOfTheColumn() {
        launch(["-CraOpenURL", "http://sitematch.invalid/", "-CraSearch", "NO"] + Self.columnArguments)
        let plus = app.buttons["bar-search"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        sleep(2)
        plus.tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("sitem")
        let row = app.descendants(matching: .any)["suggestion-0"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the open page is offered")
        let columnLeft = app.windows.firstMatch.frame.maxX - Self.column
        XCTAssertLessThanOrEqual(field.frame.maxX, columnLeft + 0.5, "the field clear of the column: \(field.frame)")
        XCTAssertLessThanOrEqual(row.frame.maxX, columnLeft + 0.5, "the row clear of the column: \(row.frame)")
        XCTAssertGreaterThan(row.frame.width, 250, "the row still spans the sheet left of the column: \(row.frame)")
        keep("search sheet beside the column")
    }

    // promise: #1682
    /// The page ends where the rail starts and runs the screen's whole height; the tabs button, the plus and the
    /// menu stand one above the other in the rail, and the page's own right-hand button is clear of the column.
    func testTheControlsStandInARailBesideTheColumn() {
        launch(["-CraOpenURL", Self.page("Rail"), "-CraSearch", "NO"] + Self.columnArguments)
        waitForPage("Rail")
        let window = app.windows.firstMatch.frame
        let railLeft = window.maxX - Self.column
        let web = app.webViews.firstMatch
        XCTAssertEqual(web.frame.maxX, railLeft, accuracy: 0.5, "the page ends at the rail: \(web.frame)")
        XCTAssertEqual(web.frame.maxY, window.maxY, accuracy: 0.5, "no bar under the page: \(web.frame)")
        let tabs = app.buttons["bar-tabs"], plus = app.buttons["bar-search"], menu = app.buttons["bar-menu"]
        for button in [tabs, plus, menu] {
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(button.frame.minX, railLeft - 0.5, "\(button.identifier) in the rail: \(button.frame)")
            XCTAssertEqual(button.frame.midX, railLeft + Self.column / 2, accuracy: 0.5, "\(button.identifier) centred in it")
        }
        XCTAssertLessThan(tabs.frame.maxY, plus.frame.minY, "tabs above the plus")
        XCTAssertLessThan(plus.frame.maxY, menu.frame.minY, "the plus above the menu")
        XCTAssertGreaterThan(plus.frame.height, plus.frame.width, "the plus stands on its end")
        let new = web.buttons["New"]
        XCTAssertTrue(new.waitForExistence(timeout: 10))
        // A web element's accessibility frame runs up to a third of a point past what the page draws (measured: the
        // page laid out 318 wide at scale 1, the button's frame ending at 318.8), so a point's slack; the column is 84.
        XCTAssertLessThanOrEqual(new.frame.maxX, railLeft + 1, "the page's button is clear of the column: \(new.frame)")
        keep("rail beside the column")

        // The rail's buttons work: the plus opens search, the tabs button the tab row.
        plus.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5), "the plus opens search")
        keep("search from the rail")
    }

    // promise: #1682
    /// Scrolling the page never takes the rail away: it costs the page none of its height.
    func testScrollingKeepsTheRail() {
        launch(["-CraOpenURL", Self.page("Scroll"), "-CraSearch", "NO"] + Self.columnArguments)
        waitForPage("Scroll")
        let menu = app.buttons["bar-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let before = menu.frame
        app.webViews.firstMatch.swipeUp()
        sleep(1)
        XCTAssertTrue(menu.isHittable, "the menu is still there after a scroll")
        XCTAssertEqual(menu.frame.minY, before.minY, accuracy: 0.5, "the rail did not move: \(menu.frame) vs \(before)")
        XCTAssertFalse(app.buttons["bar-reveal"].exists && app.buttons["bar-reveal"].isHittable, "no strip to bring a bar back")
        keep("rail after scrolling")
    }
    /// App Settings, from the tab row, and the Duo Layout row in it.
    private func openDuoLayout() -> XCUIElement {
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let row = app.buttons["setting-duo-layout"]
        scrollUntilHittable(row)
        return row
    }

    /// Picks `label` on the Duo Layout row, closes App Settings and goes back to the page.
    private func pick(_ label: String, on row: XCUIElement, page: String) {
        row.tap()
        let option = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'setting-duo-layout'", label)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "\(label) in the menu")
        option.tap()
        expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: row)
        waitForExpectations(timeout: 5)
        keep("duo layout \(label)")
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        waitForPage(page)
    }

    // promise: #1734
    /// App Settings ▸ Duo Layout, shown on the Duo: Side Column keeps the rail (#1682); Bottom Bar gives the page the
    /// full width with the bar along the bottom, as on other iPhones, and is kept in settings.json; Side Column again
    /// brings the rail back.
    func testDuoLayoutPicksTheBottomBarOrTheSideColumn() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-duo-layout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("Layout"), "-CraSearch", "NO"] + Self.columnArguments
        app.launch()
        waitForPage("Layout")
        let window = app.windows.firstMatch.frame
        let railLeft = window.maxX - Self.column
        let web = app.webViews.firstMatch
        XCTAssertEqual(web.frame.maxX, railLeft, accuracy: 0.5, "Side Column until picked: the page ends at the rail")

        var row = openDuoLayout()
        XCTAssertEqual(row.label, "Side Column")
        pick("Bottom Bar", on: row, page: "Layout")
        XCTAssertEqual(web.frame.maxX, window.maxX, accuracy: 0.5, "the page has the full width: \(web.frame)")
        let tabs = app.buttons["bar-tabs"], plus = app.buttons["bar-search"], menu = app.buttons["bar-menu"]
        for button in [tabs, plus, menu] {
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(button.frame.minY, window.maxY - 120, "\(button.identifier) in the bar at the bottom: \(button.frame)")
        }
        XCTAssertLessThan(tabs.frame.maxX, plus.frame.minX, "tabs left of the plus")
        XCTAssertLessThan(plus.frame.maxX, menu.frame.minX, "the plus left of the menu")
        XCTAssertGreaterThan(plus.frame.width, plus.frame.height, "the plus lies along the bar")
        keep("bottom bar on the duo")
        let saved = try JSONDecoder().decode(MobileSettings.self, from: Data(contentsOf: data.appendingPathComponent("settings.json")))
        XCTAssertEqual(saved.duoLayout, .bottomBar)

        row = openDuoLayout()
        XCTAssertEqual(row.label, "Bottom Bar")
        pick("Side Column", on: row, page: "Layout")
        XCTAssertEqual(web.frame.maxX, railLeft, accuracy: 0.5, "the rail is back: \(web.frame)")
        XCTAssertEqual(menu.frame.midX, railLeft + Self.column / 2, accuracy: 0.5, "the menu in the rail")
    }

    // promise: #1916
    /// App Settings ▸ Duo Layout ▸ Bar When Closed, on the closed screen (the fake column is the closed Duo's):
    /// the bar along the bottom and the page the full width, where the column would cut the page short. The open
    /// screen keeps the rail (MobileDuoLayoutTests.barWhenClosedKeepsTheRailOnlyOpen). Kept in settings.json.
    func testBarWhenClosedGivesTheClosedScreenTheBar() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-duo-open-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("Closed"), "-CraSearch", "NO"] + Self.columnArguments
        app.launch()
        waitForPage("Closed")
        let window = app.windows.firstMatch.frame
        let web = app.webViews.firstMatch
        XCTAssertEqual(web.frame.maxX, window.maxX - Self.column, accuracy: 0.5, "Side Column until picked")

        pick("Bar When Closed", on: openDuoLayout(), page: "Closed")
        XCTAssertEqual(web.frame.maxX, window.maxX, accuracy: 0.5, "closed: the page has the full width: \(web.frame)")
        let menu = app.buttons["bar-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(menu.frame.minY, window.maxY - 120, "closed: the menu in the bar at the bottom: \(menu.frame)")
        keep("bar when closed, closed screen")
        let saved = try JSONDecoder().decode(MobileSettings.self, from: Data(contentsOf: data.appendingPathComponent("settings.json")))
        XCTAssertEqual(saved.duoLayout, .barWhenClosed)
    }

    /// Not a promise: it skips off the Duo. The decision is locked by MobileSideRailTests.theStatusTextTakesTheRailsInk.
    /// On the Duo the column's clock and signal stand on the rail, not on the page's top: a page with a black header over
    /// a white body has a light rail beside it, so the time is dark, as the rail's buttons are. It was white for the
    /// header, nearly invisible on the light grey rail (GitHub's black header). Needs the Duo's own column: an iPhone's
    /// time stands over the page's band whatever its sides.
    func testTheStatusTextTakesTheRailsInk() throws {
        guard Self.isDuo else {
            throw XCTSkip("needs the iPhone Duo's status column (docs/ios.md: CRA_IOS_SIM=\"Cra Duo\")")
        }
        let page = "data:text/html,<meta/name=viewport/content=width=device-width>"
            + "<title>Header</title><body/style=margin:0;background:white><div/style=background:black;height:160px></div>"
            + "<h1>Header</h1><div/style=height:3000px></div>"
        launch(["-CraAppearance", "light", "-CraTraceNewTabDrawer", "YES", "-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Header")
        sleep(3)
        waitForTrace("dark time on the light rail") { $0.contains("status dark") && $0.contains("bar page light") }
        keep("time on the rail")
    }
}
