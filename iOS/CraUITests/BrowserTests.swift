import CraCore
import XCTest
import UIKit

/// The app driven by real taps in the simulator. Pages are `data:` addresses, so nothing here
/// needs the network. `scripts/ios.sh test` runs these and saves the screenshots they attach.
class BrowserTestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = WindowApplication()
    }

    /// Launches on an empty data folder.
    func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-CraDataDir", "fresh"] + arguments
        app.launch()
    }

    /// A slow drag on the page, `dy` points (negative is up, scrolling the page down and closing
    /// the bar), held a moment before it lifts so it ends without a flick.
    /// The fixture server `scripts/ios.sh test` starts (`iOS/Tests/popup_server.py`); run by hand,
    /// start it yourself on port 18765 with `--second-port 18767` for the other plain-HTTP port.
    var fixtureBase: String { ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765" }

    var secondFixtureBase: String { ProcessInfo.processInfo.environment["CRA_SECOND_TEST_BASE_URL"] ?? "http://127.0.0.1:18767" }

    /// A page far longer than the screen, so a drag has plenty to scroll and the bar can go.
    static let longPage = page("Tall") + "<div/style=height:5000px></div>"

    func dragThePage(_ web: XCUIElement, by dy: CGFloat) {
        let start = web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Opens `title`'s page (`page(_:)`) in a new tab from the search field.
    func openTab(_ title: String) {
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(Self.page(title) + "\n")
        waitForPage(title)
    }

    /// The number after `key` in a `-CraTraceNewTabDrawer` trace ("rise 52 field 0.00 ...").
    func traceNumber(_ key: String, in trace: String) -> Double? {
        let parts = trace.split(separator: " ")
        guard let at = parts.firstIndex(of: Substring(key)), at + 1 < parts.endIndex else { return nil }
        return Double(parts[at + 1])
    }

    /// A page with `title` as its heading. No spaces in the address (typed text with a space is
    /// a search, not an address), so attributes are separated with slashes.
    static func page(_ title: String, color: String = "white") -> String {
        "data:text/html,<meta/name=viewport/content=width=device-width><title>\(title)</title>"
            + "<body/bgcolor=\(color)><h1/style=font-family:-apple-system;padding:24px>\(title)</h1>"
    }

    func capture() -> XCUIScreenshot? {
        let captures: [(String, () -> XCUIScreenshot)] = [
            ("XCUIScreen.main", { XCUIScreen.main.screenshot() }),
            ("app.windows.firstMatch.screenshot()", { self.app.windows.firstMatch.screenshot() }),
            ("app.screenshot()", { self.app.screenshot() })
        ]
        for (name, take) in captures {
            let shot = take()
            guard let image = shot.image.cgImage, let data = image.dataProvider?.data,
                  let bytes = CFDataGetBytePtr(data) else { continue }
            let stride = image.bitsPerPixel / 8
            guard stride >= 3 else { continue }
            let blank = (0..<10).allSatisfy { row in
                (0..<10).allSatisfy { column in
                    let x = (image.width - 1) * column / 9
                    let y = (image.height - 1) * row / 9
                    let i = y * image.bytesPerRow + x * stride
                    return bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0
                }
            }
            if !blank {
                print("XCTest capture: \(name)")
                return shot
            }
        }
        print("XCTest capture: all capture paths are blank")
        return nil
    }

    /// The screenshot's colour at a point on the screen.
    func colour(_ image: UIImage, at point: CGPoint) -> (r: Int, g: Int, b: Int) {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let x = Int(point.x * image.scale), y = Int(point.y * image.scale)
        let i = y * cg.bytesPerRow + x * (cg.bitsPerPixel / 8)
        // Simulator screenshots are BGRA.
        let first = Int(bytes[i]), third = Int(bytes[i + 2])
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        return (bgra ? third : first, Int(bytes[i + 1]), bgra ? first : third)
    }

    /// Attaches the screen as `name` once it has held still: the same picture twice, a tenth of a second apart, or
    /// what it shows after a second (a blinking caret never holds still). A `sleep(1)` before each took the whole second.
    func keep(_ name: String) {
        var shot = capture()
        let end = Date().addingTimeInterval(1)
        while let before = shot, Date() < end {
            Thread.sleep(forTimeInterval: 0.1)
            guard let after = capture() else { break }
            shot = after
            if after.pngRepresentation == before.pngRepresentation { break }
        }
        guard let shot else { return }
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The screen's colour at a fraction of its width and height, as the screenshot records it.
    func screenColour(x: CGFloat, y: CGFloat) -> (r: Int, g: Int, b: Int) {
        let shot = XCUIScreen.main.screenshot().image
        guard let cg = shot.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let column = min(cg.width - 1, max(0, Int(Double(cg.width) * x)))
        let row = min(cg.height - 1, max(0, Int(Double(cg.height) * y)))
        let i = row * cg.bytesPerRow + column * (cg.bitsPerPixel / 8)
        // Simulator screenshots are BGRA.
        let first = Int(bytes[i]), third = Int(bytes[i + 2])
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        return (bgra ? third : first, Int(bytes[i + 1]), bgra ? first : third)
    }

    func waitForPage(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 20), "page \(title) never showed", file: file, line: line)
    }

    /// Waits until `element` reports `value`: a switch may move its look over a moment.
    /// Waits until `card` has held still for a frame of XCUITest's polling: a card done moving, rather than a set time.
    func waitForStillFrame(_ card: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var last = CGRect.null
        let still = NSPredicate { _, _ in
            let now = card.frame
            defer { last = now }
            return card.exists && now == last
        }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: still, evaluatedWith: nil)], timeout: 5), .completed,
                       "\(card) keeps moving", file: file, line: line)
    }

    /// Waits until `element`'s frame reads the same twice, a tenth of a second apart: a card done flying in, without a
    /// set time. At most `timeout`, then the test goes on as a `sleep` would have.
    func settle(_ element: XCUIElement, timeout: TimeInterval = 3) {
        var last = CGRect.null
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let now = element.exists ? element.frame : .null
            if !now.isNull, now == last { return }
            last = now
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    func waitForValue(_ value: String, of element: XCUIElement, timeout: TimeInterval = 5,
                      file: StaticString = #filePath, line: UInt = #line) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: timeout), .completed,
                       "\(element) still says \(element.value ?? "nothing")", file: file, line: line)
    }

    func closeShareSheet(openedFrom button: XCUIElement) {
        let activity = app.otherElements["ActivityListView"]
        let navigation = app.navigationBars["UIActivityContentView"]
        XCTAssertTrue(activity.waitForExistence(timeout: 5) || navigation.waitForExistence(timeout: 2),
                      "the share sheet opens")
        let sheet = activity.exists && !activity.frame.isEmpty ? activity : navigation
        let window = app.windows.firstMatch
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(sheet.frame.insetBy(dx: -40, dy: -40).intersects(button.frame),
                          "the share popover is attached to its source button")
        }
        // Phone sheets also expose a dismiss region; only a Popover owns an outside tap. On iOS 27 the iPhone's share
        // sheet is a popover too (a floating card with no close button that ignores a drag), and its
        // `ActivityListView` sits outside the popover's subtree, so the popover is found by itself. The tap keeps
        // clear of the status bar, which doesn't pass it on to the popover's dismiss region.
        let popover = app.popovers.firstMatch
        if popover.exists && !sheet.frame.isEmpty {
            let bounds = window.frame.insetBy(dx: 20, dy: 120)
            let points = [CGPoint(x: bounds.midX, y: bounds.minY), CGPoint(x: bounds.midX, y: bounds.maxY),
                          CGPoint(x: bounds.minX, y: bounds.midY), CGPoint(x: bounds.maxX, y: bounds.midY)]
            guard let outside = points.first(where: { !sheet.frame.contains($0) }) else {
                return XCTFail("no point inside the window and outside the share popover")
            }
            window.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: outside.x - window.frame.minX, dy: outside.y - window.frame.minY)).tap()
        } else {
            let close = app.buttons["header.closeButton"]
            if close.exists && close.isHittable {
                close.tap()
            } else {
                let visible = [activity, navigation].filter { $0.exists }.map { $0.frame.intersection(window.frame) }
                    .first { !$0.isEmpty && !$0.isNull }
                guard let visible else { return XCTFail("the share sheet has no visible drag area") }
                let origin = window.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: visible.midX - window.frame.minX,
                                                       dy: visible.minY + min(30, visible.height / 2) - window.frame.minY))
                let end = origin.withOffset(CGVector(dx: visible.midX - window.frame.minX,
                                                     dy: window.frame.height - 20))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            }
        }
        XCTAssertTrue(activity.waitForNonExistence(timeout: 5))
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))
    }

    func scrollUntilHittable(_ element: XCUIElement, scrollingDown: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        // SwiftUI List exposes its sheet scroll view as a collection view.
        let scroll = app.collectionViews.firstMatch
        for _ in 0..<10 {
            if element.isHittable { return }
            XCTAssertTrue(scroll.waitForExistence(timeout: 5), "the sheet has a scroll view", file: file, line: line)
            if scrollingDown { scroll.swipeDown() } else { scroll.swipeUp() }
        }
        XCTAssertTrue(element.isHittable, "sheet row \(element.identifier) stayed out of reach", file: file, line: line)
    }

    /// The bottom bar is back on screen once the keyboard is gone (GitHub #505: a keyboard that
    /// faded out was still counted, so the bar stayed below the screen).
    /// Waits for the bottom bar to be put away: its pill out of reach.
    func waitForBarAway(file: StaticString = #filePath, line: UInt = #line) {
        let away = expectation(for: NSPredicate(format: "isHittable == false"), evaluatedWith: app.buttons["bar-search"])
        XCTAssertEqual(XCTWaiter().wait(for: [away], timeout: 5), .completed, "the bar stayed", file: file, line: line)
    }

    /// Waits for `element` to take a tap: a control coming back as something goes away.
    func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        let hittable = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: timeout), .completed, "\(element) is out of reach",
                       file: file, line: line)
    }

    /// Waits for the `-CraTraceNewTabDrawer` trace to say what `holds` asks for, and returns it.
    @discardableResult
    func waitForTrace(_ what: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
                      _ holds: @escaping (String) -> Bool) -> String {
        let trace = app.descendants(matching: .any)["new-tab-drawer-trace"]
        let met = NSPredicate { _, _ in holds(trace.value as? String ?? "") }
        let waited = XCTWaiter().wait(for: [expectation(for: met, evaluatedWith: nil)], timeout: timeout)
        let value = trace.value as? String ?? ""
        XCTAssertEqual(waited, .completed, "\(what): \(value)", file: file, line: line)
        return value
    }

    func waitForBarOnScreen(file: StaticString = #filePath, line: UInt = #line) {
        let pill = app.buttons["bar-search"]
        let onScreen = NSPredicate { _, _ in pill.exists && pill.frame.maxY <= self.app.frame.maxY && pill.isHittable }
        let found = expectation(for: onScreen, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [found], timeout: 5), .completed, "the bar stayed off screen", file: file, line: line)
    }
}

final class SearchTests: BrowserTestCase {
    /// Arc Search comes up ready to type: the search field has the keyboard on a first launch.
    func testLaunchesReadyToType() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(field.placeholderValue, "Search...")
        keep("launch")
    }

    // promise: #505
    /// Typing shows the typed text as the first row, and Go opens it in a new tab.
    func testTypingAnAddressAndGoOpensThePage() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("example")
        XCTAssertTrue(app.staticTexts["example"].waitForExistence(timeout: 5))
        keep("typed")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7))
        field.typeText(Self.page("First") + "\n")
        waitForPage("First")
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        waitForBarOnScreen()
        keep("page")
    }

    /// A page opened from the sheet waits under the canvas colour until it has drawn, as in Arc Search, instead of
    /// showing its bare canvas (white for a dark site) first. This one holds its first paint a second.
    func testAPageOpenedFromTheSheetIsCoveredUntilItHasDrawn() {
        launch(["-CraTraceCover", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let cover = app.otherElements["new-page-cover"]
        XCTAssertFalse(cover.exists)
        field.typeText("data:text/html,<title>Slow</title><script>for(e=Date.now()+1000;Date.now()<e;);</script>"
            + "<body/style=background:%23111;color:white><h1>Slow</h1>\n")
        XCTAssertTrue(cover.waitForExistence(timeout: 2), "the new page is covered while it draws")
        // Out of sight under it, with the band behind the status bar: WebKit paints a new page white first, which
        // would show through the cover as it fades in, and the band would take that white before the page has a colour.
        XCTAssertEqual(cover.value as? String, "page hidden, band hidden")
        waitForPage("Slow")
        XCTAssertTrue(cover.waitForNonExistence(timeout: 3), "the cover comes off once the page has drawn")
        waitForBarOnScreen()
    }

    // promise: #505
    /// The pill opens search over a page, and a tap above the sheet puts it away again.
    func testThePillOpensSearchAndATapAboveClosesIt() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        keep("search-over-page")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        waitForBarOnScreen()
    }
}

final class TabSwitcherTests: BrowserTestCase {
    private func openTwoTabs() {
        launch(["-CraOpenURL", Self.page("First", color: "%23ffe9d6"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(Self.page("Second", color: "%23d6ecff") + "\n")
        waitForPage("Second")
    }

    /// The tab stack opens the row of cards focused on the older card to the page's left; a tap
    /// on either card opens it.
    func testTheRowShowsEveryTabAndATapOpensOne() {
        openTwoTabs()
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["bar-spaces"].exists)
        XCTAssertTrue(app.buttons["bar-settings"].exists)
        keep("tab-row")
        // The older card is tucked behind the newest: only its left edge can be tapped.
        app.buttons["tab-card-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("First")
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 5))
    }

    /// A picked card grows into the screen with its real page in it rather than its picture, and
    /// the page is back on screen, working, once the row has gone.
    func testAPickedCardGrowsWithItsLivePage() {
        launch(["-CraOpenURL", Self.page("First", color: "%23ffe9d6"), "-CraSearch", "NO", "-CraTraceTabOpen", "YES"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(Self.page("Second", color: "%23d6ecff") + "\n")
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        app.buttons["tab-card-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("First")
        XCTAssertEqual(app.descendants(matching: .any)["tab-open-trace"].value as? String, "live")
        XCTAssertFalse(app.otherElements["tab-switcher"].exists)
        // The page's view is in its own container again: the next row opens from it as usual.
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        // A picked tab moves to the row's end (#647): Second is the older card now.
        app.buttons["tab-card-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("Second")
        XCTAssertEqual(app.descendants(matching: .any)["tab-open-trace"].value as? String, "live")
    }

    /// A light tab picked from the row over a dark one takes the light bar as it starts to grow,
    /// not once it has landed, in a dark app too, where the row's own bar is dark.
    func testAPickedLightTabTakesTheLightBarAtOnce() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceTabOpen", "YES", "-CraAppearance", "dark"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(Self.page("Second", color: "%23101018") + "\n")
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        app.buttons["tab-card-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("First")
        // The row has no slab to crossfade: the bar's slab comes back already light. It fades in
        // with the grow rather than appearing whole, over the row's backdrop right to the screen's
        // bottom edge: no solid strip of the page's colour under the home indicator, which showed
        // light through a slab still coming in.
        XCTAssertEqual(app.descendants(matching: .any)["grow-trace"].value as? String, "light at once, slab fading in")
    }

    /// After a relaunch only the tab on screen has a page: another one picked from the row grows
    /// with its new page under its picture, which fades out as it grows, and the page loads.
    func testAPickedTabWithNoPageYetGrowsUnderItsPicture() {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First", color: "%23ffe9d6"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(Self.page("Second", color: "%23d6ecff") + "\n")
        waitForPage("Second")
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.terminate()

        app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO", "-CraTraceTabOpen", "YES"]
        app.launch()
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        app.buttons["tab-card-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        waitForPage("First")
        XCTAssertEqual(app.descendants(matching: .any)["tab-open-trace"].value as? String, "live under picture")
        XCTAssertFalse(app.otherElements["tab-switcher"].exists)
    }

    /// A card pulled down stretches on a rubber band, its neighbours making way, and springs back when let go: only for
    /// the feel of it, so no tab closes.
    func testACardPulledDownSpringsBackAndClosesNothing() {
        openTwoTabs()
        app.buttons["bar-tabs"].tap()
        let pulled = app.buttons["tab-card-0"]
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        waitForStillFrame(pulled)
        let place = pulled.frame
        // Taken by its left side: the card in front covers its right.
        pulled.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.98)),
                   withVelocity: .fast, thenHoldForDuration: 0.2)
        waitForStillFrame(pulled)
        XCTAssertEqual(pulled.frame, place, "back in its place")
        XCTAssertTrue(app.buttons["tab-card-1"].exists, "a pull down closes nothing")
    }

    /// Throwing a card upwards closes its tab; the last one gone leaves the search sheet.
    func testThrowingACardUpClosesItsTab() {
        openTwoTabs()
        app.buttons["bar-tabs"].tap()
        let newest = app.buttons["tab-card-1"]
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        settle(newest)
        newest.swipeUp(velocity: .fast)
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab-card-1"].waitForExistence(timeout: 2))
        keep("tab-row-after-close")
        app.buttons["tab-card-0"].swipeUp(velocity: .fast)
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    /// A card thrown up leaves at Arc Search's speed however slowly it was swiped, and stays opaque (#1218). Cra's
    /// first took 0.28 s from a standstill and faded; then it left at the swipe's own speed, so a slow swipe crept off
    /// at 1,200 pt a second where Arc Search's shoots off.
    // promise: #1218
    func testAThrownCardLeavesAtArcSearchsSpeed() {
        openTwoTabs()
        app.buttons["bar-tabs"].tap()
        let switcher = app.otherElements["tab-switcher"]
        let newest = app.buttons["tab-card-1"]
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        waitForStillFrame(newest)
        newest.swipeUp(velocity: 500)
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab-card-1"].waitForExistence(timeout: 2), "the slow swipe threw it")
        let readout = switcher.value as? String ?? ""
        let numbers = readout.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
        XCTAssertEqual(numbers.count, 2, readout)
        if numbers.count == 2 {
            XCTAssertLessThan(numbers[1], 2000, "a slow swipe: \(readout)")
            XCTAssertEqual(numbers[0], 5400, accuracy: 2, "it left at Arc Search's speed: \(readout)")
        }
        XCTAssertTrue(readout.hasSuffix("opaque"), readout)
    }
}

/// The bottom bar's buttons tick once under the finger and nothing as it lets go (#675,
/// Victor's call). The simulator plays no haptics, so with `-CraCountHaptics YES` each button
/// counts the ticks it played.
final class BarHapticsTests: BrowserTestCase {
    // promise: #675
    func testBarButtonsTickOnceOnPress() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraCountHaptics", "YES"])
        waitForPage("First")
        // The New Tab pill: one tick down, none up (read once the sheet has gone and the pill
        // is back on screen).
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 5))
        waitForBarOnScreen()
        XCTAssertEqual(app.buttons["bar-search"].value as? String, "ticks 1")
        // The menu button.
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-share"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["bar-menu"].value as? String, "ticks 1")
        // The tab stack, then Settings in the tab switcher.
        app.buttons["bar-tabs"].tap()
        let settings = app.buttons["bar-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertEqual(settings.value as? String, "ticks 1")
        // Back on the page by its card, where the tab stack shows again.
        app.buttons["tab-card-0"].tap()
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["bar-tabs"].value as? String, "ticks 1")
    }
}

/// The page menu's controls tick as the drawer's design says: its tiles and rows as the finger
/// comes down, Pin and Summarize again as it lets go, and the capsule's Back, Forward, Reload
/// and Copy Link only as it lets go. `-CraCountHaptics YES` keeps a running total in the hidden
/// `haptic-count` element, which outlives a tap that puts the menu away.
final class MenuHapticsTests: BrowserTestCase {
    // promise: #675
    func testTheMenusControlsTickOnPressAndRelease() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO",
                "-CraCountHaptics", "YES", "-CraFakeModel", "YES"])
        waitForPage("First")
        let counter = app.descendants(matching: .any)["haptic-count"]
        XCTAssertTrue(counter.waitForExistence(timeout: 5))
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-pin"].waitForExistence(timeout: 5))

        // Pin ticks down and up.
        assertTicks(2, counter) { app.buttons["menu-tile-pin"].tap() }
        XCTAssertEqual(app.buttons["menu-tile-pin"].label, "Pinned")

        // Display Options and the zoom stepper tick on press only.
        assertTicks(1, counter) { app.buttons["menu-row-displayOptions"].tap() }
        XCTAssertTrue(app.buttons["menu-zoom-in"].waitForExistence(timeout: 3))
        assertTicks(1, counter) { app.buttons["menu-zoom-in"].tap() }
        XCTAssertEqual(app.buttons["menu-zoom-value"].label, "110%")
        assertTicks(1, counter) { app.buttons["menu-zoom-value"].tap() }

        // The address ticks on press and opens the sheet to edit it; a second page gives Back
        // and Forward their release-only ticks without putting the menu away.
        assertTicks(1, counter) { app.staticTexts["menu-host"].tap() }
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-back"].waitForExistence(timeout: 5))
        assertTicks(1, counter) { app.buttons["menu-back"].tap() }
        assertTicks(1, counter) { app.buttons["menu-forward"].tap() }

        // Reload and Copy Link tick as the finger lets go, and put the menu away.
        assertTicks(1, counter) { app.buttons["menu-reload"].tap() }
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-copy-link"].waitForExistence(timeout: 5))
        assertTicks(1, counter) { app.buttons["menu-copy-link"].tap() }
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))

        // Share ticks on press only.
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-share"].waitForExistence(timeout: 5))
        assertTicks(1, counter) { app.buttons["menu-tile-share"].tap() }
        closeShareSheet(openedFrom: app.buttons["bar-menu"])

        // Summarize ticks down and up.
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-summarize"].waitForExistence(timeout: 5))
        assertTicks(2, counter) { app.buttons["menu-tile-summarize"].tap() }
        // The summary sheet, in whatever state: this one-heading page never gets an overview
        // here (ReadingTests checks the summary itself, on an article).
        XCTAssertTrue(app.buttons["summary-close"].waitForExistence(timeout: 10))
        app.buttons["summary-close"].tap()
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 5))

        // The footer ticks on press only and puts the menu away.
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-reload-without-blockers"].waitForExistence(timeout: 5))
        assertTicks(1, counter) { app.buttons["menu-reload-without-blockers"].tap() }
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))

        // Find on Page ticks on press only.
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-findOnPage"].waitForExistence(timeout: 5))
        assertTicks(1, counter) { app.buttons["menu-tile-findOnPage"].tap() }
    }

    private func assertTicks(_ expected: Int, _ counter: XCUIElement,
                             file: StaticString = #filePath, line: UInt = #line,
                             _ action: () -> Void) {
        let before = Int(counter.value as? String ?? "") ?? -1
        action()
        let after = Int(counter.value as? String ?? "") ?? -1
        XCTAssertEqual(after - before, expected, "ticks on one press", file: file, line: line)
    }
}

final class PillPressTests: BrowserTestCase {
    /// Held down, the New Tab pill is pressed in to 94 %, as Arc Search's. The bar used to set the pill's frame while
    /// it was scaled, which grew it back to full size under the finger and puffed it up past its size on a tap.
    func testThePillStaysPressedInWhileHeld() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        waitForBarOnScreen()
        let rest = app.buttons["bar-search"].frame
        app.terminate()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraHoldPill", "YES"])
        waitForPage("First")
        waitForBarOnScreen()
        sleep(1)
        let held = app.buttons["bar-search"].frame
        XCTAssertEqual(held.width, rest.width * 0.94, accuracy: 1, "held \(held), at rest \(rest)")
        XCTAssertEqual(held.height, rest.height * 0.94, accuracy: 1, "held \(held), at rest \(rest)")
        XCTAssertEqual(held.midX, rest.midX, accuracy: 1)
        XCTAssertEqual(held.midY, rest.midY, accuracy: 1)
    }
}

final class PageMenuTests: BrowserTestCase {
    /// The page menu grows out of the bar as the new tab drawer does (asked for on 30 Nov 2026): the bar's material
    /// in the drawer's colour reaches its top and the bar's buttons leave; dragged down and let go, it goes back into
    /// the bar, its address capsule folding into the plus.
    func testThePageMenuGrowsOutOfTheBarAndDragsBackIntoIt() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceNewTabDrawer", "YES"])
        waitForPage("First")
        app.buttons["bar-menu"].tap()
        let tile = app.buttons["menu-tile-share"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        waitForTrace("the bar reaches the menu's top in the drawer's colour, its buttons gone") {
            (self.traceNumber("rise", in: $0) ?? 0) > 200 && $0.contains("material 1.00") && $0.contains("tabs off")
        }
        keep("page menu grown out of the bar")
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.6))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        waitForTrace("the bar is only the bar again, in its own colour and with its buttons") {
            $0.hasPrefix("rise 0 ") && $0.contains("material 0.00") && $0.contains("tabs live")
        }
        XCTAssertFalse(tile.exists && tile.isHittable, "the menu went")
        waitForValue("capsule into the plus", of: app.descendants(matching: .any)["menu-close-trace"])
        waitUntilHittable(app.buttons["bar-search"])
    }

    /// Dragged down to the bar and held, the page menu keeps the bar's tabs and menu buttons away; they come back only
    /// once the finger lets go (asked for on 30 Nov 2026).
    func testThePageMenuHeldDownKeepsTheBarsButtonsAwayUntilLetGo() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceNewTabDrawer", "YES"])
        waitForPage("First")
        app.buttons["bar-menu"].tap()
        let tile = app.buttons["menu-tile-share"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        waitForTrace("the menu is up") { (self.traceNumber("rise", in: $0) ?? 0) > 200 }
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.6))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        let held = app.descendants(matching: .any)["new-tab-drawer-drag-trace"].value as? String ?? ""
        XCTAssertLessThan(traceNumber("rise", in: held) ?? .infinity, 40, "held down at the bar: \(held)")
        XCTAssertTrue(held.contains("tabs off"), "the buttons stayed away while held: \(held)")
        // Let go, they come back.
        waitUntilHittable(app.buttons["bar-tabs"])
        waitUntilHittable(app.buttons["bar-menu"])
    }

    // promise: #670
    func testShareFromThePageMenu() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        let menu = app.buttons["bar-menu"]
        menu.tap()
        app.buttons["menu-tile-share"].tap()
        closeShareSheet(openedFrom: menu)
        menu.tap()
        XCTAssertTrue(app.buttons["menu-tile-share"].waitForExistence(timeout: 5))
    }

    /// The page's share sheet offers iOS's Add to Home Screen, as Arc Search's does: a web page's web view goes in
    /// beside its address (MobilePageShare). Before, only the address went, and iOS left the action out. The page is
    /// the fixture server's, since iOS offers it only for http(s) pages.
    // promise: #1307
    func testThePageShareSheetOffersAddToHomeScreen() {
        launch(["-CraOpenURL", fixtureBase + "/plain", "-CraSearch", "NO"])
        waitForPage("Plain HTTP Fixture")
        let menu = app.buttons["bar-menu"]
        menu.tap()
        app.buttons["menu-tile-share"].tap()
        let action = app.cells.matching(NSPredicate(format: "label == %@", "Add to Home Screen")).firstMatch
        // The sheet lists every action in its tree, ones past the end of its row too, so no scrolling is needed.
        let found = action.waitForExistence(timeout: 8)
        XCTAssertTrue(found, "Add to Home Screen is in the page's share sheet")
        closeShareSheet(openedFrom: menu)
    }

    // promise: #670
    func testHoldingTheMenuSharesThePage() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        let menu = app.buttons["bar-menu"]
        menu.press(forDuration: 1.5)
        closeShareSheet(openedFrom: menu)
        menu.tap()
        XCTAssertTrue(app.buttons["menu-tile-share"].waitForExistence(timeout: 5))
    }

    /// The up arrow opens the menu on the page's site, with Arc Search's tiles and rows.
    func testTheMenuShowsThePageAndItsControls() {
        launch(["-CraOpenURL", "https://example.com/", "-CraSearch", "NO"])
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 10))
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.staticTexts["menu-host"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["menu-host"].label, "example.com")
        // Arc Search 1.49's menu (Victor's recording): four tiles, Display Options, Site Settings.
        for tile in ["findOnPage", "pin", "share"] { XCTAssertTrue(app.buttons["menu-tile-\(tile)"].exists, tile) }
        for row in ["displayOptions", "siteSettings"] { XCTAssertTrue(app.buttons["menu-row-\(row)"].exists, row) }
        XCTAssertTrue(app.buttons["menu-copy-link"].exists)
        XCTAssertFalse(app.buttons["menu-back"].isEnabled)
        keep("page-menu")
        // Display Options opens in place to its four rows.
        XCTAssertFalse(app.buttons["menu-row-translate"].isHittable)
        app.buttons["menu-row-displayOptions"].tap()
        for row in ["translate", "readerMode", "requestDesktopSite"] {
            XCTAssertTrue(app.buttons["menu-row-\(row)"].waitForExistence(timeout: 3), row)
        }
        keep("page-menu-options")
        // Zooming shows the percentage, and a tap on it goes back to the page's own size.
        app.buttons["menu-zoom-in"].tap()
        XCTAssertEqual(app.buttons["menu-zoom-value"].label, "110%")
        app.buttons["menu-zoom-value"].tap()
        XCTAssertFalse(app.buttons["menu-zoom-value"].exists)
        // A tap on the dimmed page puts the menu away.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))
    }

    /// Copy Link acts and puts the menu away. (That trackers are left out is CleanURL's test.)
    func testCopyLinkPutsTheMenuAway() {
        launch(["-CraOpenURL", Self.page("First") + "?utm_source=test", "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-copy-link"].waitForExistence(timeout: 5))
        app.buttons["menu-copy-link"].tap()
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))
    }
}

final class SettingsTests: BrowserTestCase {
    // promise: #670
    func testShareCraFromSettings() {
        openSettingsShare("setting-share-cra")
    }

    // promise: #670
    func testExportDataFromSettings() {
        openSettingsShare("setting-export-data")
    }

    private func openSettingsShare(_ identifier: String) {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        let button = app.buttons[identifier]
        scrollUntilHittable(button)
        button.tap()
        closeShareSheet(openedFrom: button)
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
    }

    /// What opens over Settings closes back to it, with its own button as with a swipe: the X of "Sync with Cra for Mac",
    /// the Archive's check and Downloads' Done took Settings away too and left the tabs.
    // promise: #2513
    func testWhatOpensOverSettingsClosesBackToSettings() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        for (row, close) in [("settings-archive", "archive-done"), ("settings-downloads", "Done"), ("setting-sync", "spaces-close")] {
            let row = app.buttons[row]
            scrollUntilHittable(row)
            row.tap()
            XCTAssertTrue(app.buttons[close].waitForExistence(timeout: 5), "\(close) didn't open")
            let covered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == false"), object: row)
            XCTAssertEqual(XCTWaiter().wait(for: [covered], timeout: 5), .completed, "\(close) didn't open over Settings")
            keep("over-settings-\(close)")
            // Settings has a Done of its own under the sheet: the one in reach is the sheet's.
            let button = app.buttons.matching(identifier: close).allElementsBoundByIndex.first { $0.isHittable }
            XCTAssertNotNil(button, "\(close) is out of reach")
            button?.tap()
            waitUntilHittable(row)
        }
    }

    /// Site Settings opens from the page menu on the page's site, and a switch flipped there is
    /// still flipped when the sheet is opened again.
    func testSiteSettingsKeepsASitesChoice() {
        launch(["-CraOpenURL", "https://example.com/", "-CraSearch", "NO"])
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 10))
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-siteSettings"].tap()
        XCTAssertTrue(app.staticTexts["EXAMPLE.COM SETTINGS"].waitForExistence(timeout: 5))
        let ads = app.switches["setting-block-ads"]
        XCTAssertEqual(ads.value as? String, "1")
        keep("site-settings")
        ads.switches.firstMatch.tap()
        waitForValue("0", of: ads)
        app.buttons["Done"].tap()
        app.buttons["menu-row-siteSettings"].tap()
        XCTAssertTrue(app.switches["setting-block-ads"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["setting-block-ads"].value as? String, "0")
        // App Settings is one step further, with the global options behind their own row.
        scrollUntilHittable(app.buttons["setting-app-settings"])
        XCTAssertTrue(app.buttons["setting-app-settings"].waitForExistence(timeout: 5))
        app.buttons["setting-app-settings"].tap()
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        keep("app-settings")
        app.buttons["setting-global-site-settings"].tap()
        XCTAssertTrue(app.switches["setting-block-ads"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Default Site Settings"].exists)
        XCTAssertTrue(app.staticTexts["default-site-settings-caption"].exists)
        keep("default-site-settings")
        XCTAssertEqual(app.switches["setting-block-ads"].value as? String, "1", "the site's choice leaves the global one alone")
    }

    // promise: #674
    func testAppSettingsOpensTallOnIPadAndHalfOnIPhone() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        keep("app-settings-open")
        if MobileScreenClass.of(size: app.frame.size, isPad: UIDevice.current.userInterfaceIdiom == .pad).opensSheetsFull {
            XCTAssertLessThan(app.buttons["Done"].frame.minY, app.frame.height / 3,
                              "App Settings opened as a short card on a pad or wide screen")
        } else {
            XCTAssertGreaterThan(app.buttons["Done"].frame.minY, app.frame.height * 0.4,
                                 "App Settings did not open at medium height on a phone screen")
        }
    }

    /// The bottom of App Settings as in Arc Search 1.49: Sync, the share capsule, Contact the
    /// Team, Show Onboarding, Privacy Policy, Open Source Licenses (the block list's notices) and
    /// the version.
    func testOpenSourceLicensesShowTheBlockListsNotices() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        let licenses = app.buttons["setting-licenses"]
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        scrollUntilHittable(licenses)
        XCTAssertTrue(app.buttons["setting-sync"].exists)
        XCTAssertTrue(app.buttons["setting-share-cra"].exists)
        XCTAssertTrue(app.buttons["setting-contact"].exists)
        keep("app-settings-bottom")
        licenses.tap()
        let notice = app.staticTexts["licenses-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.label.contains("AdAway"), "the CC BY list is credited")
        XCTAssertTrue(notice.label.contains("Anudeep"), "the MIT list is credited")
    }

    /// A tab thrown out of the row is in the Archive, and a tap there brings it back.
    func testAnArchivedTabComesBackFromTheArchive() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        app.buttons["tab-card-1"].swipeUp(velocity: .fast)
        XCTAssertFalse(app.buttons["tab-card-1"].waitForExistence(timeout: 2))
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["settings-archive"].waitForExistence(timeout: 5))
        app.buttons["settings-archive"].tap()
        let row = app.buttons["archive-row-Second"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["TODAY"].exists)
        keep("archive")
        row.tap()
        waitForPage("Second")
    }
}

final class BlockingTests: BrowserTestCase {
    /// A page that loads Google Analytics' script and puts what became of it in its title. With
    /// the blockers on the script is stopped at once and the menu counts it; with Block Trackers
    /// off for the page the request is let through and nothing is counted. The tab's card is
    /// asked for the title: web content changed by script does not reach the test's view of the
    /// page.
    func testAListedScriptIsStoppedAndCountedUntilItsBlockerIsSwitchedOff() {
        let page = "data:text/html,<meta name=viewport content='width=device-width'><title>waiting</title><h1>Blocking</h1>"
            + "<script src='https://www.google-analytics.com/analytics.js' onload=\"document.title='script-loaded'\" onerror=\"document.title='script-stopped'\"></script>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Blocking")
        app.buttons["bar-menu"].tap()
        let footer = app.buttons["menu-reload-without-blockers"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.value as? String, "Cra scrubbed 1 tracker")
        keep("blocked-count")
        // The page has no site of its own, so its Site Settings are the global ones.
        app.buttons["menu-row-siteSettings"].tap()
        let trackers = app.switches["setting-block-trackers"]
        XCTAssertTrue(trackers.waitForExistence(timeout: 5))
        trackers.switches.firstMatch.tap()
        XCTAssertEqual(trackers.value as? String, "0")
        app.buttons["Done"].tap()
        app.buttons["menu-reload"].tap()
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 5))
        sleep(6)
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.staticTexts["menu-host"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["menu-reload-without-blockers"].value as? String ?? "", "")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        // Let through, the request is the network's business: it loads, or is still on its way on
        // a slow or filtered network. Stopped by a rule it would have failed at once.
        XCTAssertNotEqual(card.label, "script-stopped")
    }

    // promise: #570
    /// Manga sites' pop-up ads (#570) load from Monetag's loader and zone scripts, on domains that
    /// change every few days. This page asks for both from domains no list has; Cra's filters stop
    /// them by their path, before any network, and the menu counts both. Without the filters the
    /// two requests go out, fail on hosts that don't exist, and nothing is counted.
    func testAnAdLoaderFromAnUnlistedDomainIsStoppedByItsPath() {
        let page = "data:text/html,<meta name=viewport content='width=device-width'><title>Manga</title><h1>Manga</h1>"
            + "<script src='https://cra-test-570-loader.com/btag.min.js'></script>"
            + "<script src='https://qwertyuiopcra.net/5/9357427/'></script>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Manga")
        app.buttons["bar-menu"].tap()
        let footer = app.buttons["menu-reload-without-blockers"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.value as? String, "Cra scrubbed 2 trackers")
        keep("ad-loader-blocked")
    }

    // promise: #570
    /// A list added under Block Lists applies its path rules, not only its domains (#570). The list,
    /// served by the local fixture server, has a path rule for a script on `cra.localhost`, which no
    /// list has, a hiding rule and a scriptlet Cra doesn't have. Its row says so; then a reload of the
    /// page stops the script (the tab's title says which of onload/onerror ran) and the menu counts it.
    /// Before #570 the list had no domains, so its fetch failed and the script loaded.
    func testAnAddedListsPathRuleStopsAScriptFromAnUnlistedDomain() throws {
        let base = ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765"
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        // Added as Add List would, but over http: the fixture server is plain http on the loopback,
        // which the app's fetch may reach and Add List refuses to type in.
        try #"{"hasSeenOnboarding": true, "hasSeenBlockTip": true, "customBlocklists": ["\#(base)/cra-570/list.txt"]}"#
            .write(to: data.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        // The page comes from the fixture server too: XCUITest drops the quotes its onerror needs.
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", base + "/cra-570/page", "-CraSearch", "NO"]
        app.launch()
        waitForPage("Path rule")

        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        app.buttons["setting-global-site-settings"].tap()
        XCTAssertTrue(app.buttons["setting-block-lists"].waitForExistence(timeout: 5))
        app.buttons["setting-block-lists"].tap()
        XCTAssertTrue(app.staticTexts["Cra test list 570"].waitForExistence(timeout: 30), "the list was fetched")
        let summary = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "2 rules · 1 rule Cra can’t use · ")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "the row says what the list applies")
        keep("added-list-full-rules")
        app.buttons["Done"].tap()

        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        app.buttons["tab-card-0"].tap()
        waitForPage("Path rule")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-reload"].waitForExistence(timeout: 5))
        app.buttons["menu-reload"].tap()
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 5))
        sleep(3)
        app.buttons["bar-menu"].tap()
        let footer = app.buttons["menu-reload-without-blockers"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.value as? String, "Cra scrubbed 1 tracker", "the added list's path rule is counted")
        keep("added-list-path-blocked")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.label, "loader-stopped", "WebKit stopped the script")
    }

    // promise: #2641
    /// An added list's scriptlets and hiding by text run on the page (#2641), where they were counted as rules Cra
    /// can't use. The list, served by the local fixture server, answers the page's paywall flag before the page's own
    /// script reads it and hides the notices that start with "Subscribe", one of them added after the page loaded.
    /// "Reload without ad blockers" shows the page as it is, and after a relaunch the kept list runs on the first page.
    func testAnAddedListsScriptletsAndTextRulesRunOnThePage() throws {
        let base = ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765"
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try #"{"hasSeenOnboarding": true, "hasSeenBlockTip": true, "customBlocklists": ["\#(base)/cra-2641/list.txt"]}"#
            .write(to: data.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", base + "/cra-2641/page", "-CraSearch", "NO"]
        app.launch()
        waitForPage("Page rules")

        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        app.buttons["setting-global-site-settings"].tap()
        XCTAssertTrue(app.buttons["setting-block-lists"].waitForExistence(timeout: 5))
        app.buttons["setting-block-lists"].tap()
        XCTAssertTrue(app.staticTexts["Cra test list 2641"].waitForExistence(timeout: 30), "the list was fetched")
        let summary = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "2 rules · 1 rule Cra can’t use · ")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "the row counts them as rules in use")
        keep("added-list-page-rules")
        app.buttons["Done"].tap()

        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        app.buttons["tab-card-0"].tap()
        waitForPage("Page rules")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-reload"].waitForExistence(timeout: 5))
        app.buttons["menu-reload"].tap()
        assertPageRulesRan("after a reload")
        keep("added-list-page-rules-ran")

        app.buttons["bar-menu"].tap()
        let footer = app.buttons["menu-reload-without-blockers"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        footer.tap()
        XCTAssertTrue(app.webViews.staticTexts["Story locked"].waitForExistence(timeout: 10), "without blockers no scriptlet runs")
        XCTAssertTrue(app.webViews.staticTexts["Subscribe now"].exists, "nor is the notice hidden")

        app.terminate()
        app.launch()
        assertPageRulesRan("on the first page after a launch")
    }

    private func assertPageRulesRan(_ when: String) {
        XCTAssertTrue(app.webViews.staticTexts["Story open"].waitForExistence(timeout: 40), "the scriptlet ran before the page's script, \(when)")
        XCTAssertTrue(app.webViews.staticTexts["All added"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Subscribe later"].waitForNonExistence(timeout: 5), "a notice added later is hidden, \(when)")
        XCTAssertFalse(app.webViews.staticTexts["Subscribe now"].exists, "the notice is hidden, \(when)")
        XCTAssertTrue(app.webViews.staticTexts["Weather today"].exists, "another notice stays, \(when)")
    }

    // promise: #507
    /// An added list blocks from the first page after launch (#507): its kept copy in the data
    /// folder is compiled before that page loads, even when the list can't be fetched again
    /// (`.invalid` never resolves), and what it stops is counted in the menu like Cra's own list.
    /// The copy is named for its address (CraCore's keptCopiesInTestsMatchTheirAddresses). The image
    /// is from www.google.com, which Cra's own list leaves alone: let through, it loads and nothing is
    /// counted. (Its title isn't asked: script changes don't reach the tab card.) The copy holds
    /// 100,000 more domains, new each run, so it compiles afresh and well after Cra's own lists are
    /// looked up: a first page that didn't wait for it (MobileBlockerReadiness) would load the image.
    func testAKeptBlockListStopsItsDomainsFromTheFirstPage() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        let lists = data.appendingPathComponent("Blocklists", isDirectory: true)
        try FileManager.default.createDirectory(at: lists, withIntermediateDirectories: true)
        try #"{"hasSeenOnboarding": true, "hasSeenBlockTip": true, "customBlocklists": ["https://lists.invalid/kept.txt"]}"#
            .write(to: data.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let kept = """
        # Cra block list (added in Settings). One domain per line; a domain also blocks its subdomains.
        # url: https://lists.invalid/kept.txt
        # title: Kept list
        # fetched: 2026-01-01T00:00:00Z
        # skipped: 0
        www.google.com

        """
        let run = UUID().uuidString.prefix(8).lowercased()
        let filler = (0..<100_000).map { "ad\($0).run-\(run).example" }.joined(separator: "\n")
        try (kept + filler + "\n").write(to: lists.appendingPathComponent("dac256c30d0d3b6d.txt"), atomically: true, encoding: .utf8)

        let page = "data:text/html,<meta name=viewport content='width=device-width'><title>Kept list</title><h1>Kept list</h1>"
            + "<img src='https://www.google.com/favicon.ico?cra-test'>"
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", page, "-CraSearch", "NO"]
        app.launch()
        waitForPage("Kept list")
        app.buttons["bar-menu"].tap()
        let footer = app.buttons["menu-reload-without-blockers"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.value as? String, "Cra scrubbed 1 tracker", "the added list's block is counted")
        keep("kept-list-blocked")
    }

    // promise: #507
    /// Default Site Settings ▸ Block Lists (#507): an http:// address is refused (the app can't
    /// load one), an https:// one becomes a row that says what became of its fetch, and a swipe
    /// removes it. `.invalid` never resolves, so the fetch fails without the network.
    func testAnAddedBlockListShowsItsFetchAndCanBeRemoved() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        app.buttons["setting-global-site-settings"].tap()
        let lists = app.buttons["setting-block-lists"]
        XCTAssertTrue(lists.waitForExistence(timeout: 5))
        lists.tap()
        let add = app.buttons["block-lists-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))

        add.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("http://lists.invalid/hosts")
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(app.alerts["That isn’t a list address"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()

        add.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("lists.invalid/abpindo.txt")
        app.alerts.buttons["Add"].tap()
        let row = app.descendants(matching: .any)["block-list-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["lists.invalid"].exists)
        XCTAssertTrue(app.staticTexts["Couldn’t reach the list. Cra tries again later."].waitForExistence(timeout: 30))
        keep("block-lists")

        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertFalse(app.staticTexts["lists.invalid"].waitForExistence(timeout: 2))
    }

    /// Arc Search 1.49's tip (Victor's recording, 1:59): the first page that had something
    /// stopped says so over the bar, once; the × puts it away and it doesn't come back.
    func testTheFirstBlockedPageShowsTheTipOnce() {
        let page = "data:text/html,<meta name=viewport content='width=device-width'><title>Tracked</title><h1>Tracked</h1>"
            + "<script src='https://www.google-analytics.com/analytics.js'></script>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        // The tip itself says the page loaded (the page's own text reaches the test unreliably).
        let title = app.staticTexts["block-tip-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "Cra just blocked 1 tracker")
        keep("block-tip")
        app.buttons["block-tip-close"].tap()
        XCTAssertFalse(title.waitForExistence(timeout: 2))
        app.buttons["bar-menu"].tap()
        app.buttons["menu-reload"].tap()
        sleep(4)
        XCTAssertFalse(app.staticTexts["block-tip-title"].exists, "the tip shows once")
    }

    /// Restoring the original page asks whether that fixed it (3:20); a thumbs-up turns the
    /// site's blockers off, kept in its Site Settings.
    func testRestoringThePageAsksWhetherItFixedIt() {
        launch(["-CraOpenURL", "https://example.com/", "-CraSearch", "NO"])
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 10))
        sleep(2)
        app.buttons["bar-menu"].tap()
        app.buttons["menu-reload-without-blockers"].tap()
        let yes = app.buttons["fix-yes"]
        XCTAssertTrue(yes.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["fix-question-label"].label, "Did it fix the issue?")
        keep("fix-question")
        yes.tap()
        XCTAssertEqual(app.staticTexts["fix-question-label"].label, "Blockers disabled for example.com")
        keep("blockers-disabled")
        sleep(3)
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-siteSettings"].tap()
        let trackers = app.switches["setting-block-trackers"]
        XCTAssertTrue(trackers.waitForExistence(timeout: 5))
        XCTAssertEqual(trackers.value as? String, "0")
        XCTAssertEqual(app.switches["setting-block-ads"].value as? String, "0")
    }
}

final class GestureTests: BrowserTestCase {
    private func drag(fromX: CGFloat, toX: CGFloat, y: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: fromX, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: toX, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func openSecondTab() {
        openTab("Second")
    }

    /// A flick up that starts on the tab stack button.
    private func flickUpFromTheTabButton() {
        let start = app.buttons["bar-tabs"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
    }

    /// A swipe along the bottom bar goes to the neighbouring tab: right for the older one, left
    /// for the newer.
    func testSwipingTheBarMovesBetweenTabs() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openSecondTab()
        // Read from the page on screen: picking a card in the row would move it to the row's end (#647).
        drag(fromX: 0.3, toX: 0.9, y: 0.95)
        waitForPage("First")
        XCTAssertFalse(app.webViews.staticTexts["Second"].exists)
        drag(fromX: 0.8, toX: 0.2, y: 0.95)
        waitForPage("Second")
        XCTAssertFalse(app.webViews.staticTexts["First"].exists)
    }

    /// A swipe along the bar brings the tab beside in as a page swipe's tabs come: to the right the older tab, to the
    /// left the newer, and the page works once it is in place.
    func testSwipingTheBarBringsTheTabBeside() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTraceTabOpen", "YES"])
        waitForPage("First")
        openSecondTab()
        drag(fromX: 0.3, toX: 0.9, y: 0.95)
        waitForPage("First")
        XCTAssertEqual(app.descendants(matching: .any)["tab-open-trace"].value as? String, "swiped along the bar")
        XCTAssertFalse(app.webViews.staticTexts["Second"].exists)
        drag(fromX: 0.8, toX: 0.2, y: 0.95)
        waitForPage("Second")
        XCTAssertFalse(app.webViews.staticTexts["First"].exists)
    }

    /// A swipe right across a tab's first page archives the tab and shows the one before it; the
    /// swipe back left reopens it.
    func testSwipingBackOnAFirstPageArchivesTheTabAndTheOppositeSwipeReopensIt() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openSecondTab()
        drag(fromX: 0.3, toX: 0.95, y: 0.5)
        sleep(1)
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["tab-card-0"].label, "First")
        XCTAssertFalse(app.buttons["tab-card-1"].exists, "the swiped tab left the row")
        app.buttons["tab-card-0"].tap()
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 5))
        sleep(1)
        drag(fromX: 0.8, toX: 0.1, y: 0.5)
        sleep(1)
        waitForPage("Second")
    }

    /// The tabs button opens on the card behind the page, the one to its left, and a tap on the
    /// row's background goes back to the page that was on screen rather than that card.
    func testTheTabRowOpensOnTheLeftCardAndOutsideGoesBackToThePage() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        app.buttons["bar-tabs"].tap()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        settle(cards.firstMatch)
        // The focused card is the one in the middle of the screen: First, the tab to the left,
        // which is also the first card of the row.
        let middle = app.windows.firstMatch.frame.midX
        let focused = cards.allElementsBoundByIndex.first { abs($0.frame.midX - middle) < 3 }
        XCTAssertEqual(focused?.label, "First")
        // The empty background returns to Second, the page that was open.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        waitForPage("Second")
        XCTAssertFalse(app.buttons["tab-card-0"].exists)
    }

    /// After a swipe along the bar to a tab short of the row's newest end, the row opens on that
    /// tab's own card rather than the one to its left.
    func testTheTabRowOpensOnASwipedToTabsOwnCard() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraReadCardTitles", "YES"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        drag(fromX: 0.3, toX: 0.9, y: 0.95)
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        settle(cards.firstMatch)
        // Only the card in focus shows its title (`testOnlyTheFocusedCardIsTitled...`).
        let focused = cards.allElementsBoundByIndex.first { ($0.value as? String)?.hasPrefix("title to ") == true }
        XCTAssertEqual(focused?.label, "Second")
    }

    // promise: #537
    /// A flick up from the tab button goes to the tab in front in the button, the page's left
    /// neighbour in the row, not the tab looked at last (since 29 Nov 2026), and the next flick
    /// comes back (Arc Search's toggle).
    func testFlickingUpFromTheTabButtonTogglesTheTwoLatestTabs() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        openTab("Third")
        // A swipe along the bar to Second: Third was on screen last, but First is in front in
        // the button.
        drag(fromX: 0.3, toX: 0.9, y: 0.95)
        sleep(1)
        waitForPage("Second")
        flickUpFromTheTabButton()
        XCTAssertFalse(app.buttons["tab-card-0"].exists, "the flick switches tabs; it does not open the row")
        waitForPage("First")
        // First went to the row's end with Second just before it, in front in the button.
        flickUpFromTheTabButton()
        waitForPage("Second")
        flickUpFromTheTabButton()
        waitForPage("First")
        keep("flicked back")
    }

    // promise: #537
    /// The flick works from beside the tab button too, towards the pill, leaning the way a
    /// thumb does: the reporter's follow-up found the row opening when it missed the button.
    func testFlickingUpBesideTheTabButtonStillSwitches() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        let button = app.buttons["bar-tabs"]
        // 40 pt right of the button's centre and a little lower: outside its 47 pt circle.
        let start = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 40, dy: 6))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.65)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
        XCTAssertFalse(app.buttons["tab-card-0"].exists, "the flick switches tabs; it does not open the row")
        waitForPage("First")
        keep("flicked from beside the button")
    }

    // promise: #537
    /// The flick works from the bar's top edge too, above the button's own height: the pan
    /// begins a few points up the way, and that used to be read as a start above the bar, so
    /// the row opened instead.
    func testFlickingUpFromTheBarsTopEdgeStillSwitches() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        openTab("Second")
        let button = app.buttons["bar-tabs"]
        // Just inside the bar's top edge: the button's expanded 47 pt frame starts 6 pt above
        // the visual circle, and the bar's own top is 8 pt above that.
        let start = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: -(button.frame.height / 2 + 4)))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
        XCTAssertFalse(app.buttons["tab-card-0"].exists, "the flick switches tabs; it does not open the row")
        waitForPage("First")
        keep("flicked from the bar's top edge")
    }

    // promise: #509
    /// With the bar scrolled away, a tap on the bottom edge brings it back: a swipe up there can
    /// open the app switcher instead.
    func testATapOnTheBottomEdgeBringsTheBarBack() {
        launch(["-CraOpenURL", Self.page("Tall") + "<div/style=height:5000px></div>", "-CraSearch", "NO"])
        waitForPage("Tall")
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable)
        app.webViews.firstMatch.swipeUp()
        let gone = expectation(for: NSPredicate(format: "isHittable == false"), evaluatedWith: pill)
        wait(for: [gone], timeout: 5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995)).tap()
        let back = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [back], timeout: 5)
        keep("bar back")
    }

    /// Dragging the search sheet down puts it away when there is a page behind it.
    func testDraggingTheSearchSheetDownClosesIt() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 180)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1))
    }
}

final class CollapseBottomBarTests: BrowserTestCase {
    // promise: #505
    /// With Collapse Bottom Bar switched off (GitHub #505) scrolling down leaves the bar where it
    /// is. First a swipe puts it away with the switch on, so the swipe is known to scroll.
    func testWithCollapseBottomBarOffScrollingKeepsTheBar() {
        launch(["-CraOpenURL", Self.page("Tall") + "<div/style=height:20000px></div>", "-CraSearch", "NO"])
        waitForPage("Tall")
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable)
        app.webViews.firstMatch.swipeUp()
        let gone = expectation(for: NSPredicate(format: "isHittable == false"), evaluatedWith: pill)
        wait(for: [gone], timeout: 5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995)).tap()
        waitForBarOnScreen()

        // A data: page has no site, so its Site Settings are the global ones.
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-siteSettings"].tap()
        let collapse = app.switches["setting-collapse-bottom-bar"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 5))
        XCTAssertEqual(collapse.value as? String, "1")
        collapse.switches.firstMatch.tap()
        XCTAssertEqual(collapse.value as? String, "0")
        app.buttons["Done"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))

        for _ in 0..<3 {
            app.webViews.firstMatch.swipeUp()
            sleep(1)
            XCTAssertTrue(pill.isHittable, "the bar collapsed with Collapse Bottom Bar off")
        }
        waitForBarOnScreen()
        keep("collapse-off")
    }

    /// The bar rides with the finger: a drag that ends pointing down closes it however little the
    /// bar itself got, and a drag back up opens it again.
    func testTheBarFollowsTheDragAndSnapsOpenOrClosed() {
        launch(["-CraOpenURL", Self.longPage, "-CraSearch", "NO"])
        waitForPage("Tall")
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable)
        let page = app.webViews.firstMatch
        dragThePage(page, by: -200)
        waitForBarAway()
        keep("bar closed")
        // Back up the page: the bar comes with the finger and the direction it was let go in.
        dragThePage(page, by: 60)
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [shown], timeout: 5)
        keep("bar follows the drag")
    }

    /// Scrolling back up brings the bar only past the dead zone (`MobileBarCollapse.deadZone`,
    /// 20 pt): a short drag down the page leaves a closed bar closed, and a longer one opens it.
    func testAShortDragUpThePageLeavesTheBarAway() {
        launch(["-CraOpenURL", Self.longPage, "-CraSearch", "NO"])
        waitForPage("Tall")
        let pill = app.buttons["bar-search"]
        let web = app.webViews.firstMatch
        dragThePage(web, by: -200)
        XCTAssertTrue(app.buttons["bar-reveal"].waitForExistence(timeout: 5), "the drag down the page put the bar away")

        dragThePage(web, by: 18)
        sleep(1)
        XCTAssertTrue(app.buttons["bar-reveal"].exists, "18 pt back up is inside the dead zone")
        XCTAssertFalse(pill.isHittable)
        keep("short drag, bar still away")

        dragThePage(web, by: 80)
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [shown], timeout: 5)
        keep("past the dead zone, bar back")
    }

    /// A quick flick back up the page brings the bar back even when it is shorter than the dead
    /// zone: the page carries on scrolling up, and the bar goes with it (`MobileBarCollapse.flickSpeed`).
    func testAQuickFlickUpThePageBringsTheBarBack() {
        launch(["-CraOpenURL", Self.longPage, "-CraSearch", "NO"])
        waitForPage("Tall")
        let pill = app.buttons["bar-search"]
        let web = app.webViews.firstMatch
        dragThePage(web, by: -200)
        XCTAssertTrue(app.buttons["bar-reveal"].waitForExistence(timeout: 5), "the drag down the page put the bar away")

        let start = web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // A real flick: XCUITest's own `.fast` lets go of so short a drag at under 300 pt/s.
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 25)),
                    withVelocity: XCUIGestureVelocity(4000), thenHoldForDuration: 0)
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [shown], timeout: 5)
        keep("flicked back, bar back")
    }

    /// Flinging to the very bottom of a page and letting its bounce run leaves the bar closed:
    /// the page's own offset used to count as scrolling up, so the bounce brought the bar back
    /// and the page jiggled as its inset changed under it.
    func testABounceAtTheBottomDoesNotBringTheBarBack() {
        launch(["-CraOpenURL", Self.page("End") + "<div/style=height:2400px></div>", "-CraSearch", "NO"])
        waitForPage("End")
        let pill = app.buttons["bar-search"]
        let page = app.webViews.firstMatch
        for _ in 0..<3 {
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05,
                       thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)),
                       withVelocity: .fast, thenHoldForDuration: 0)
        }
        sleep(2)
        XCTAssertFalse(pill.isHittable, "the bar came back from the bounce at the bottom")
        keep("bottom of the page")
    }

    /// A page exactly one screen tall (100svh) has no scroll of its own, so its bar cannot be
    /// put away: hiding it would reveal nothing the page could scroll to.
    func testAFullHeightPageKeepsTheBar() {
        let (pill, web) = openFullHeightPage()
        dragThePage(web, by: -200)
        sleep(1)
        XCTAssertTrue(pill.isHittable, "the bar left a page with nothing to scroll")
        keep("full height page keeps its bar")
    }

    /// A link from a page taller than the screen, its bar away, to one that fits its screen:
    /// the bar comes back, since there is nothing left behind it to hide.
    func testAPageThatFitsBringsTheBarBack() {
        let base = fixtureBase
        launch(["-CraOpenURL", base + "/tall", "-CraSearch", "NO"])
        waitForPage("Tall Fixture")
        let pill = app.buttons["bar-search"]
        let web = app.webViews.firstMatch
        dragThePage(web, by: -80)
        waitForBarAway()
        let link = web.links["Short page"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        waitForPage("Plain HTTP Fixture")
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [shown], timeout: 5)
        keep("short page brings the bar back")
    }

    /// A page whose own content shrinks until it fits, under a bar that was away, brings it
    /// back: the same rule, without a new address.
    func testAPageThatShrinksToFitBringsTheBarBack() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Shrinking</title>"
                + "<h1>Shrinking</h1>"
                + "<div/style=height:200px></div>"
                + "<details/open><summary/style=font-size:32px>Shrink</summary>"
                + "<div/style=height:4000px></div></details>", "-CraSearch", "NO"])
        waitForPage("Shrinking")
        let pill = app.buttons["bar-search"]
        let web = app.webViews.firstMatch
        dragThePage(web, by: -80)
        waitForBarAway()
        web.buttons["Shrink"].tap()
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [shown], timeout: 5)
        keep("shrinking page brings the bar back")
    }

    /// A page that starts one screen tall keeps its bar; grown taller it scrolls and the bar
    /// can go with it; shrunk back to one screen, the bar returns and stays. Its summary is
    /// fixed, so it adds no height while the page is closed and stays reachable once scrolled.
    func testAGrowingPageLetsTheBarHideAndFitsAgainToLockIt() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Grow</title>"
                + "<body/style=margin:0>"
                + "<section/style=height:100svh><h1>Grow</h1></section>"
                + "<details><summary/style=position:fixed;top:300px;left:24px;font-size:32px>More</summary>"
                + "<div/style=height:2000px></div></details>", "-CraSearch", "NO"])
        waitForPage("Grow")
        let pill = app.buttons["bar-search"]
        let web = app.webViews.firstMatch
        // One screen tall: nothing to scroll, so the bar stays.
        dragThePage(web, by: -200)
        sleep(1)
        XCTAssertTrue(pill.isHittable, "the bar left a page with nothing to scroll")
        // Grown taller than the screen: the page scrolls again and the bar goes with the drag.
        web.buttons["More"].tap()
        sleep(1)
        dragThePage(web, by: -120)
        waitForBarAway()
        // Back to one screen: the bar returns, and a drag leaves it in place.
        web.buttons["More"].tap()
        let shown = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: pill)
        wait(for: [shown], timeout: 5)
        dragThePage(web, by: -200)
        sleep(1)
        XCTAssertTrue(pill.isHittable, "the bar left a page that fits again")
        keep("grown and shrunk page")
    }

    /// A page only 60 points longer than its screen keeps its bar: there is too little to scroll
    /// for hiding it to show anything.
    func testAPageOnlySlightlyLongerKeepsTheBar() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Barely</title>"
                + "<body/style=margin:0><section/style=height:100svh>"
                + "<h1/style=margin:0;padding:24px>Barely</h1></section><div/style=height:60px></div>", "-CraSearch", "NO"])
        waitForPage("Barely")
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable)
        dragThePage(app.webViews.firstMatch, by: -200)
        sleep(1)
        XCTAssertTrue(pill.isHittable, "the bar left a page with only 60 points to scroll")
        keep("barely scrollable")
    }

    /// A page that keeps its bar but runs past it can still scroll its bottom clear: the last
    /// 44 points are not trapped under the bar.
    func testALockedPagesBottomScrollsClear() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Barely</title>"
                + "<body/style=margin:0><section/style=height:100svh>"
                + "<h1/style=margin:0;padding:24px>Barely</h1></section>"
                + "<button/style=display:block;width:100vw;height:44px;font-size:20px>Bottom</button>", "-CraSearch", "NO"])
        waitForPage("Barely")
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable)
        let bottom = app.webViews.buttons["Bottom"]
        XCTAssertTrue(bottom.waitForExistence(timeout: 5))
        app.webViews.firstMatch.swipeUp()
        sleep(1)
        XCTAssertTrue(pill.isHittable, "the bar stays on a page only 44 points longer")
        XCTAssertTrue(bottom.isHittable, "the bottom scrolls clear of the bar: \(bottom.frame)")
        XCTAssertLessThanOrEqual(bottom.frame.maxY, pill.frame.minY - 12 + 4,
                                 "the bottom sits above the bar: \(bottom.frame)")
    }

    /// Flicks that land while the bar is still settling from the last one, up and down in turn,
    /// leave it at one of its ends every time.
    func testFlicksLandingOnASettleLeaveTheBarAtAnEnd() {
        launch(["-CraOpenURL", Self.longPage, "-CraSearch", "NO"])
        waitForPage("Tall")
        let web = app.webViews.firstMatch
        let start = web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<6 {
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -20)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 20)),
                        withVelocity: .fast, thenHoldForDuration: 0)
        }
        sleep(1)
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable || app.buttons["bar-reveal"].exists, "the bar was left between its ends")
    }

    /// A page exactly one screen tall (100svh), opened, its bar in place.
    private func openFullHeightPage() -> (pill: XCUIElement, web: XCUIElement) {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Full</title>"
                + "<body/style=margin:0><section/style=height:100svh;background:%23eef><h1>Full</h1></section>", "-CraSearch", "NO"])
        waitForPage("Full")
        let pill = app.buttons["bar-search"]
        XCTAssertTrue(pill.isHittable)
        return (pill, app.webViews.firstMatch)
    }
}

final class ReadingTests: BrowserTestCase {
    static let article: String = {
        let paragraphs = [
            "Pizza is a dish of Italian origin made of a flattened base of leavened dough topped with tomato and cheese.",
            "The dough rests for a day so that it stretches without tearing and bakes with large bubbles at its edge.",
            "A wood fired oven reaches four hundred degrees and bakes a pizza in about ninety seconds.",
            "Naples protects the recipe of its pizza with rules about flour, tomatoes and the size of the base.",
        ]
        let body = paragraphs.map { "<p>\($0)</p>" }.joined()
        return "data:text/html,<meta name=viewport content='width=device-width'><title>About Pizza</title>"
            + "<nav>Menu Home Shop</nav><article><h1>About Pizza</h1>\(body)</article><footer>Copyright</footer>"
    }()

    // promise: #670
    /// The Summarize tile shrinks the page into its card and shows the summary with its credit;
    /// the close button brings the page back.
    func testSummarizeShowsTheSummaryAndClosesBackToThePage() {
        launch(["-CraOpenURL", Self.article, "-CraSearch", "NO", "-CraFakeModel", "YES"])
        waitForPage("About Pizza")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-summarize"].waitForExistence(timeout: 5))
        app.buttons["menu-tile-summarize"].tap()
        let overview = app.staticTexts["summary-overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 10))
        // The canned model answers with the article's own opening lines: its heading, then its sentences.
        XCTAssertEqual(overview.label, "About Pizza.")
        XCTAssertTrue(app.staticTexts["Summarized for you by Cra"].exists)
        XCTAssertTrue(app.staticTexts["Point 1"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Pizza is a dish of Italian origin'")).firstMatch.exists)
        // Copy and Share once it is written.
        XCTAssertTrue(app.buttons["summary-copy"].exists)
        app.buttons["summary-share"].tap()
        closeShareSheet(openedFrom: app.buttons["summary-share"])
        keep("summary")
        app.buttons["summary-close"].tap()
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["summary-overview"].waitForExistence(timeout: 1))
    }

    // promise: #1617
    func testSummaryStatusBarTextFollowsItsAppearance() {
        let darkArticle = Self.article.replacingOccurrences(of: "<nav>", with: "<body bgcolor=black text=white><nav>")
        for (appearance, article, pageStatus, summaryStatus) in [
            ("dark", Self.article, "dark", "light"),
            ("light", darkArticle, "light", "dark")
        ] {
            launch(["-CraOpenURL", article, "-CraSearch", "NO", "-CraFakeModel", "YES",
                    "-CraAppearance", appearance, "-CraTraceNewTabDrawer", "YES"])
            waitForPage("About Pizza")
            waitForTrace("status over the page in \(appearance) mode") { $0.contains("status \(pageStatus)") }
            app.buttons["bar-menu"].tap()
            XCTAssertTrue(app.buttons["menu-tile-summarize"].waitForExistence(timeout: 5))
            app.buttons["menu-tile-summarize"].tap()
            XCTAssertTrue(app.staticTexts["summary-overview"].waitForExistence(timeout: 10))
            // Report the summary's contrast in both appearances even if the first is wrong.
            continueAfterFailure = true
            waitForTrace("status over the summary in \(appearance) mode") { $0.contains("status \(summaryStatus)") }
            continueAfterFailure = false
            keep("summary-\(appearance)-status-bar")
            app.buttons["summary-close"].tap()
            XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 5))
            waitForTrace("status after closing the summary in \(appearance) mode") { $0.contains("status \(pageStatus)") }
            app.terminate()
        }
    }

    // promise: #1294
    /// A refused summary is asked for again as plain text and shows its sections; a page the model declines
    /// altogether says so, not that it has too little text.
    func testARefusedSummaryIsWrittenAsPlainTextAndADeclinedOneSaysSo() {
        launch(["-CraOpenURL", Self.article, "-CraSearch", "NO", "-CraFakeModel", "REFUSES"])
        waitForPage("About Pizza")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-summarize"].waitForExistence(timeout: 5))
        app.buttons["menu-tile-summarize"].tap()
        let overview = app.staticTexts["summary-overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 10))
        XCTAssertEqual(overview.label, "About Pizza.")
        XCTAssertTrue(app.staticTexts["Point 1"].exists)
        XCTAssertFalse(app.staticTexts["summary-failed"].exists)

        app.terminate()
        launch(["-CraOpenURL", Self.article, "-CraSearch", "NO", "-CraFakeModel", "DECLINES"])
        waitForPage("About Pizza")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-summarize"].waitForExistence(timeout: 5))
        app.buttons["menu-tile-summarize"].tap()
        let failed = app.staticTexts["summary-failed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 10))
        XCTAssertEqual(failed.label, "Apple Intelligence couldn't summarize this page.")
        keep("summary-declined")
    }

    // promise: #1353
    /// On a phone without Apple Intelligence the page menu's top row had an empty slot where Summarize
    /// goes. Arc Search puts Reader Mode there: the tile opens Reader, and reads "Exit Reader Mode" to close it.
    func testReaderModeTileTakesSummarizesSlot() {
        // A phone that can't run Apple Intelligence, as the reporter's iPhone 14 Pro (the simulator can).
        launch(["-CraOpenURL", Self.article, "-CraSearch", "NO", "-CraAIState", "unsupported"])
        waitForPage("About Pizza")
        app.buttons["bar-menu"].tap()
        let tile = app.buttons["menu-tile-readerMode"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["menu-tile-summarize"].exists)
        let find = app.buttons["menu-tile-findOnPage"], pin = app.buttons["menu-tile-pin"]
        XCTAssertLessThan(find.frame.midX, tile.frame.midX, "Reader Mode follows Find on Page")
        XCTAssertLessThan(tile.frame.midX, pin.frame.midX, "and comes before Pin")
        XCTAssertEqual(tile.label, "Reader Mode")
        keep("reader-tile")
        tile.tap()
        XCTAssertTrue(app.webViews["reader"].waitForExistence(timeout: 10))
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertEqual(tile.label, "Exit Reader Mode")
        tile.tap()
        XCTAssertFalse(app.webViews["reader"].waitForExistence(timeout: 2))
    }

    /// Reader shows the article without the page's navigation and footer, and the tile closes it again.
    func testReaderShowsTheArticleAlone() {
        launch(["-CraOpenURL", Self.article, "-CraSearch", "NO"])
        waitForPage("About Pizza")
        XCTAssertTrue(app.webViews.staticTexts["Copyright"].exists)
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-displayOptions"].tap()
        XCTAssertTrue(app.buttons["menu-row-readerMode"].waitForExistence(timeout: 3))
        app.buttons["menu-row-readerMode"].tap()
        let reader = app.webViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        XCTAssertTrue(reader.staticTexts["About Pizza"].waitForExistence(timeout: 5))
        XCTAssertFalse(reader.staticTexts["Copyright"].exists)
        XCTAssertFalse(reader.staticTexts["Menu Home Shop"].exists)
        keep("reader")
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-displayOptions"].tap()
        XCTAssertTrue(app.buttons["menu-row-readerMode"].waitForExistence(timeout: 3))
        app.buttons["menu-row-readerMode"].tap()
        XCTAssertFalse(app.webViews["reader"].waitForExistence(timeout: 2))
    }
}

final class BrowseForMeTests: BrowserTestCase {
    // promise: #1619
    func testBrowseForMeLoaderTakesOverTheStatusBand() {
        launch(["-CraAppearance", "light", "-CraTraceNewTabDrawer", "YES", "-CraFakeModel", "YES",
                "-CraSearch", "NO", "-CraOpenURL", Self.page("Dark", color: "black")])
        waitForPage("Dark")
        waitForTrace("light status text over the dark page") { $0.contains("status light") }
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        let reading = app.staticTexts["browse-reading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 5))
        waitForTrace("dark status text over the white loader") { $0.contains("status dark") && reading.exists }
        waitForTrace("dark page colours for the bottom bar over the loader") {
            $0.contains("bar page dark") && reading.exists
        }
        keep("browse-loading-band")
    }

    /// "Browse for Me" on a suggestion shows the sites being read, then the page made from them,
    /// in a tab of its own.
    func testBrowseForMeReadsSitesAndMakesAPage() {
        launch(["-CraFakeModel", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.staticTexts["browse-reading"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["browse-reading"].label, "Reading 3 web pages")
        XCTAssertEqual(app.staticTexts["browse-query"].label, "pizza ovens")
        XCTAssertTrue(app.staticTexts["alpha.example"].exists)
        keep("browse-loading")
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.webViews.staticTexts["Read 3 web pages"].exists)
        keep("browse-page")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["tab-card-0"].label, "About pizza ovens")
    }
}

final class BrowseSwipeTests: BrowserTestCase {
    /// A swipe along the bar towards a Browse for Me tab whose answer was never saved, let go
    /// short, leaves the page on screen clear: the answer's loading screen belongs to its own tab
    /// and does not stay over this one.
    func testACancelledSwipeTowardsAnUnsavedAnswerLeavesThePageClear() {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraFakeModel", "YES", "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.staticTexts["browse-query"].waitForExistence(timeout: 5))
        // Back to First while the answer is still being made, and away before it is saved.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)),
                   withVelocity: .fast, thenHoldForDuration: 0)
        waitForPage("First")
        XCUIDevice.shared.press(.home)
        app.terminate()

        app.launchArguments = ["-CraDataDir", data.path, "-CraFakeModel", "YES", "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        // Towards the answer's tab, let go short of switching.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.95))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.95)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertTrue(app.webViews.staticTexts["First"].exists, "still on First")
        XCTAssertFalse(app.staticTexts["browse-query"].exists, "the answer's loading screen stays with its own tab")
    }
}

final class AppleIntelligenceSwitchTests: BrowserTestCase {
    // promise: #792
    /// App Settings ▸ Apple Intelligence off (#792, not in Arc Search): the search sheet no longer offers
    /// Browse for Me, and the switch stays to turn it back on.
    func testSwitchingAppleIntelligenceOffTakesBrowseForMeAway() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraFakeModel", "YES"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("pizza ovens")
        XCTAssertTrue(app.buttons["browse-for-me"].firstMatch.waitForExistence(timeout: 5), "offered while on")
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 400)), withVelocity: .fast, thenHoldForDuration: 0)

        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 5))
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        let toggle = app.switches["setting-apple-intelligence"]
        scrollUntilHittable(toggle)
        XCTAssertEqual(toggle.value as? String, "1", "on by default")
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        keep("apple-intelligence-off")
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()

        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("pizza ovens")
        sleep(2)
        XCTAssertFalse(app.buttons["browse-for-me"].firstMatch.exists, "not offered once switched off")
    }
}

final class BrowseFollowUpTests: BrowserTestCase {
    /// A follow-up chip at the end of a Browse for Me page asks it in a new Browse for Me.
    func testAFollowUpChipBrowsesForItsQuestion() {
        launch(["-CraFakeModel", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 15))
        let followUp = app.webViews.links["best pizza ovens"]
        for _ in 0..<4 where !followUp.isHittable { app.webViews.firstMatch.swipeUp() }
        XCTAssertTrue(followUp.waitForExistence(timeout: 5), "the follow-up is offered")
        XCTAssertTrue(app.webViews.staticTexts["Sources"].exists)
        keep("browse-follow-ups")
        // The swipes' momentum ends before the tap: a link still gliding takes it somewhere else.
        settle(followUp)
        followUp.tap()
        XCTAssertTrue(app.staticTexts["browse-query"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["browse-query"].label, "best pizza ovens")
    }

    // promise: #2064
    /// An elliptical follow-up chip ("what about next year" after "when is thanksgiving") carries
    /// the earlier question's context into its search, answer and editable query capsule (#2064).
    func testAnEllipticalFollowUpKeepsTheFirstQuestionsContext() {
        launch(["-CraFakeModel", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("when is thanksgiving")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.webViews.staticTexts["About when is thanksgiving"].waitForExistence(timeout: 15))
        let followUp = app.webViews.links["what about next year"]
        for _ in 0..<4 where !followUp.isHittable { app.webViews.firstMatch.swipeUp() }
        XCTAssertTrue(followUp.waitForExistence(timeout: 5), "the elliptical follow-up is offered")
        settle(followUp)
        followUp.tap()
        XCTAssertTrue(app.staticTexts["browse-query"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["browse-query"].label, "what about next year")
        XCTAssertTrue(app.webViews.staticTexts["About when is thanksgiving what about next year"].waitForExistence(timeout: 15),
                      "the follow-up answer keeps the first question's context")
        XCTAssertTrue(app.webViews.staticTexts["Alpha on when is thanksgiving what about next year"].exists,
                      "the search query carried the first question's context")
        let capsule = app.webViews.links["what about next year"].firstMatch
        XCTAssertTrue(capsule.waitForExistence(timeout: 5))
        settle(capsule)
        capsule.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "when is thanksgiving what about next year",
                       "editing the follow-up capsule keeps the full contextual query")
    }
}

final class BrowseQueryEditTests: BrowserTestCase {
    /// The question at the top of a Browse for Me page opens the search sheet with it, to change.
    func testTheQuestionCapsuleOpensItForEditing() {
        launch(["-CraFakeModel", "YES", "-CraFakeSuggestions", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        app.buttons["browse-for-me"].firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 15))
        sleep(1) // the page slides up into place as the loading screen fades
        app.webViews.links["pizza ovens"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "pizza ovens", "the question is ready to change")
        XCTAssertTrue(app.descendants(matching: .any)["suggestion-1"].waitForExistence(timeout: 5), "with its suggestions")
    }
}

final class StarterQuestionsTests: BrowserTestCase {
    /// On its side an iPhone has no room for the coach mark over the field: half of its text ran off the top.
    func testTheCoachMarkStaysAwayInLandscape() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad has the room in landscape")
        // A failed check skips `defer`, which left the simulator on its side for the next test.
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        launch(["-CraFakeModel", "YES"])
        let coachMark = app.staticTexts["coach-mark"]
        XCTAssertTrue(coachMark.waitForExistence(timeout: 10), "upright it shows")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        sleep(2)
        keep("coach-mark-landscape")
        XCTAssertFalse(coachMark.exists, "on its side it would be cut off: \(coachMark.exists ? coachMark.frame : .zero)")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(coachMark.waitForExistence(timeout: 5), "and it is back upright")
    }

    /// Someone new sees Arc Search's sample questions under the empty field until a first search.
    func testStarterQuestionsShowUntilTheFirstSearch() {
        launch(["-CraFakeModel", "YES"])
        let starter = app.staticTexts["how do i make my boss like me"]
        XCTAssertTrue(starter.waitForExistence(timeout: 10), "the starter questions are there")
        // Arc Search 1.49's coach mark points at the first question's Browse for Me.
        XCTAssertTrue(app.staticTexts["coach-mark"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["coach-mark"].label, "Tap Browse for Me for a faster answer")
        keep("starter-questions")
        app.buttons["browse-for-me"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["browse-query"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["browse-query"].label, "how do i make my boss like me")
        XCTAssertFalse(app.staticTexts["coach-mark"].exists, "the coach mark goes with the sheet")
        XCTAssertTrue(app.webViews.staticTexts["About how do i make my boss like me"].waitForExistence(timeout: 15))
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        // The page behind shows the question too: look at the sheet's first row.
        XCTAssertFalse(app.descendants(matching: .any)["suggestion-0"].waitForExistence(timeout: 2), "gone after the first search")
    }
}

final class IncognitoTests: BrowserTestCase {
    /// The mask in the search field turns the sheet incognito; a page opened then has a dark band with "Incognito" in
    /// it, is a frosted card in the tab row that stays when it is left, and is not archived once it is closed.
    func testAnIncognitoTabIsAFrostedCardInTheRowAndStaysOutOfTheArchive() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraReadCardTitles", "YES"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["incognito-note"].exists)
        app.buttons["search-incognito"].tap()
        XCTAssertTrue(app.staticTexts["incognito-note"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["incognito-note"].label, "You're browsing Incognito")
        waitForValue("On", of: app.buttons["search-incognito"])
        keep("incognito")
        field.typeText(Self.page("Secret") + "\n")
        waitForPage("Secret")
        let band = app.staticTexts["incognito-band"]
        XCTAssertTrue(band.waitForExistence(timeout: 3), "the band says Incognito")
        XCTAssertEqual(band.label, "Incognito")
        // Left of the word, under the status bar's own row.
        let top = screenColour(x: 0.15, y: 0.06)
        XCTAssertLessThan(top.r + top.g + top.b, 90, "the band is the incognito bar's dark over a white page: \(top)")
        keep("incognito band")
        app.buttons["bar-tabs"].tap()
        let secret = app.buttons["tab-card-1"]
        XCTAssertTrue(secret.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["tab-card-0"].label, "First")
        XCTAssertEqual(secret.label, "Secret")
        XCTAssertTrue((secret.value as? String ?? "").contains("frosted"), "no picture of the private page")
        waitForStillFrame(secret)
        keep("incognito card")
        // Brought into focus, it is titled, with "Incognito tab" under the title, faded in with it.
        app.otherElements["tab-switcher"].swipeLeft()
        let subtitled = NSPredicate { _, _ in (secret.value as? String ?? "").contains("subtitled") }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: subtitled, evaluatedWith: nil)], timeout: 3), .completed,
                       "says Incognito tab: \(secret.value ?? "")")
        waitForStillFrame(secret)
        keep("incognito card in focus")
        app.otherElements["tab-switcher"].swipeRight()
        waitForStillFrame(app.buttons["tab-card-0"])
        // Left for another tab, it stays.
        app.buttons["tab-card-0"].tap()
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        // Picked, First went to the row's newest end.
        let left = app.buttons.matching(NSPredicate(format: "label == 'Secret'")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 5), "left, it stays in the row")
        // Thrown away, it closes and is not archived.
        waitForStillFrame(left)
        left.swipeUp(velocity: .fast)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'Secret'")).firstMatch.waitForExistence(timeout: 2))
        app.buttons["bar-settings"].tap()
        app.buttons["settings-archive"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["archive-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["archive-row-Secret"].exists)
        keep("archive-empty")
    }

    /// An incognito tab is kept in memory only: its page's picture, its site's icon, its place in its page and the
    /// site's cookies, storage and caches never reach the disk, while it is open or as the app goes to the background, when
    /// every other tab's place and the tab list are written down. The private site is `localhost`, which nothing else
    /// in the test opens, so any file naming it, or the tab's id, is the private tab's.
    func testAnIncognitoTabWritesNothingToDisk() {
        let base = ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765"
        let site = base.replacingOccurrences(of: "127.0.0.1", with: "localhost")
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTracePrivateDisk", "YES"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText(site + "/private-traces\n")
        waitForPage("Private Traces")
        // Its site's icon fetched, its page's picture taken as the row opens.
        app.buttons["bar-tabs"].tap()
        let trace = app.descendants(matching: .any)["private-disk-trace"]
        let kept = NSPredicate { _, _ in (trace.value as? String ?? "").hasPrefix("in memory: icon picture;") }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: kept, evaluatedWith: nil)], timeout: 10), .completed,
                       "its icon and picture in memory: \(trace.value ?? "")")
        XCTAssertTrue((trace.value as? String ?? "").hasSuffix("on disk: none"), "\(trace.value ?? "")")
        // The app goes to the background: every page's place and the tab list are written down, the private one's not.
        app.buttons["tab-card-0"].tap()
        waitForPage("First")
        XCUIDevice.shared.press(.home)
        app.activate()
        waitForPage("First")
        XCTAssertTrue((trace.value as? String ?? "").hasSuffix("on disk: none"), "\(trace.value ?? "")")
    }

    // promise: #1190
    /// In the app switcher, Cra's card shows a normal page as it is; a private page is covered in incognito's dark with
    /// the mask, as iOS also keeps that picture when the app goes to the background, and the cover is gone again once
    /// the app is back.
    func testAPrivatePageIsCoveredInTheAppSwitcher() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTracePrivacyCover", "YES"])
        waitForPage("First")
        let trace = app.descendants(matching: .any)["privacy-cover-trace"]
        let cover = app.descendants(matching: .any)["privacy-cover"]
        XCTAssertTrue(trace.waitForExistence(timeout: 5))
        /// Swipes up from the bottom edge and holds, into the app switcher, and reads Cra's card there: the frontmost, on the
        /// right, so its right part, not the screen's middle, where another app's card sits once one has been opened
        /// (Messages, after ExternalLinkTests: the test read its white card as Cra's, 8 Dec 2026).
        func cardInTheSwitcher(_ name: String) -> (r: Int, g: Int, b: Int) {
            let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998))
                .press(forDuration: 0.05, thenDragTo: spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)),
                       withVelocity: .slow, thenHoldForDuration: 1.5)
            sleep(2)
            keep(name)
            return screenColour(x: 0.8, y: 0.35)
        }
        let open = cardInTheSwitcher("switcher-normal-page")
        XCTAssertGreaterThan(open.r + open.g + open.b, 600, "a normal page shows in its card: \(open)")
        XCTAssertFalse(cover.exists)
        app.activate()
        waitForPage("First")
        XCUIDevice.shared.press(.home)
        app.activate()
        waitForPage("First")
        XCTAssertEqual(trace.value as? String, "at background: shown", "a normal page keeps its picture")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText(Self.page("Secret") + "\n")
        waitForPage("Secret")
        let covered = cardInTheSwitcher("switcher-private-page")
        XCTAssertLessThan(covered.r + covered.g + covered.b, 60, "the private page's card is incognito's dark: \(covered)")
        XCTAssertTrue(cover.exists)
        let lifted = NSPredicate { _, _ in !cover.exists }
        app.activate()
        waitForPage("Secret")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: lifted, evaluatedWith: nil)], timeout: 3), .completed,
                       "back in the app, the page shows again")
        XCTAssertTrue(app.staticTexts["incognito-band"].exists)
        XCUIDevice.shared.press(.home)
        app.activate()
        waitForPage("Secret")
        XCTAssertEqual(trace.value as? String, "at background: covered", "covered too when iOS keeps its picture")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: lifted, evaluatedWith: nil)], timeout: 3), .completed)
    }

    /// A download from an incognito tab lands in the Downloads folder and is listed under Settings ▸ Downloads while
    /// the app runs, but downloads.json never gets it, so nothing on disk says where it came from (as on the Mac, #899).
    /// The file's name and bytes don't name the private site, so only that list would.
    func testAnIncognitoDownloadIsListedButNotSaved() {
        let base = ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765"
        let site = base.replacingOccurrences(of: "127.0.0.1", with: "localhost")
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraTracePrivateDisk", "YES"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText(site + "/private-traces\n")
        waitForPage("Private Traces")
        app.webViews.links["Get file"].tap()
        let toast = app.buttons["download-toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 10))
        XCTAssertTrue(toast.label.contains("private-file"), toast.label)
        let trace = app.descendants(matching: .any)["private-disk-trace"]
        XCTAssertTrue((trace.value as? String ?? "").hasSuffix("on disk: none"), "\(trace.value ?? "")")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        app.buttons["settings-downloads"].tap()
        // A run before may have left a private-file.txt, so this one may be numbered.
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'download-row-private-file'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "listed while the app runs")
        keep("incognito-download-listed")
    }
}

final class SpacesTests: BrowserTestCase {
    // promise: #839
    /// Each sheet background reaches both window edges, including the side safe area.
    func testSpacesBackgroundsReachTheWindowEdges() throws {
        func waitForStableFrame(_ element: XCUIElement) {
            var previous: CGRect?
            let settled = expectation(for: NSPredicate { _, _ in
                guard element.exists, element.isHittable else {
                    previous = nil
                    return false
                }
                let frame = element.frame
                defer { previous = frame }
                return !frame.isEmpty && frame == previous
            }, evaluatedWith: element)
            wait(for: [settled], timeout: 5)
        }

        func checkEdges(_ state: String, at windowY: CGFloat? = nil) throws {
            let shot = try XCTUnwrap(capture()?.image,
                                     "\(state): XCTest screen capture is blank on this display; the edge check cannot judge Cra here")
            let window = app.windows.firstMatch.frame
            let pixels = try XCTUnwrap(shot.cgImage)
            let width = CGFloat(pixels.width) / shot.scale
            let height = CGFloat(pixels.height) / shot.scale
            // Inner-screen fallback captures can be portrait-shaped for a landscape window.
            XCTAssertEqual(width / height, window.width / window.height, accuracy: 0.01,
                           "\(state): XCTest capture pixel layout does not match the window; the edge check cannot judge this display")
            let y = windowY.map { ($0 - window.minY) / window.height * height } ?? height * 0.72
            let left = colour(shot, at: CGPoint(x: 4, y: y))
            let right = colour(shot, at: CGPoint(x: width - 4, y: y))
            XCTAssertTrue(abs(left.r - right.r) <= 6 && abs(left.g - right.g) <= 6 && abs(left.b - right.b) <= 6,
                          "\(state): left \(left), right \(right)")
        }

        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["sync-card-open"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(app.staticTexts["sync-title"].waitForExistence(timeout: 10))
        waitForStableFrame(app.staticTexts["sync-title"])
        try checkEdges("Sync intro")

        app.terminate()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraHoldConnecting", "YES"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        XCTAssertTrue(app.staticTexts["spaces-connecting"].waitForExistence(timeout: 2))
        waitForStableFrame(app.staticTexts["spaces-connecting"])
        try checkEdges("Connecting")
        XCTAssertTrue(app.staticTexts["spaces-connecting"].exists, "captured while Connecting is visible")

        app.terminate()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        XCTAssertTrue(app.buttons["share-prompt-no-thanks"].waitForExistence(timeout: 10))
        waitForStableFrame(app.buttons["share-prompt-no-thanks"])
        try checkEdges("Share prompt")

        app.terminate()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraAppearance", "dark"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 10))
        waitForStableFrame(noThanks)
        noThanks.tap()
        let icon = app.buttons["space-icon-Personal"]
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        waitForStableFrame(icon)
        // The icon centre is inside the bar, below its hairline and above the bottom safe area.
        try checkEdges("Dark Spaces icon bar", at: icon.frame.midY)
    }

    /// The tab row's left button shows the Mac's Spaces: the pinned tabs and folders of each,
    /// folders shut until a tap opens them (Arc Search), and a tap on a tab that opens it here.
    func testTheMacsSpacesOpenFromTheTabRow() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        // The first time the Spaces arrive, Arc Search asks about its share extension.
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["spaces-close"].exists, "the prompt has no close button")
        noThanks.tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["space-title"].firstMatch.label, "Personal")
        XCTAssertFalse(app.buttons["space-tab-Docs"].exists, "a folder starts shut")
        XCTAssertTrue(app.buttons["space-tab-A Story"].exists)
        app.buttons["space-folder-Work"].tap()
        XCTAssertTrue(app.buttons["space-tab-Docs"].waitForExistence(timeout: 2))
        keep("spaces")
        app.buttons["space-folder-Work"].tap()
        XCTAssertFalse(app.buttons["space-tab-Docs"].waitForExistence(timeout: 1))
        app.buttons["space-icon-Play"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Play'")).firstMatch.waitForExistence(timeout: 3))
        app.buttons["space-icon-Personal"].tap()
        app.buttons["space-tab-Inbox"].tap()
        waitForPage("Inbox")
    }

    // promise: #1446
    /// A folder's icon from the Mac shows on the phone as the Mac draws it: Arc's star on Work's front, a bulb
    /// alone in the Ideas folder's place, in light mode and dark. The phone drew every folder plain.
    func testTheMacsFolderIconsShowInTheSpaces() {
        for appearance in ["light", "dark"] {
            launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraDemoFolderIcons", "YES",
                    "-CraFolderGlyphReadout", "YES", "-CraAppearance", appearance])
            waitForPage("First")
            app.buttons["bar-tabs"].tap()
            XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
            app.buttons["bar-spaces"].tap()
            let noThanks = app.buttons["share-prompt-no-thanks"]
            if noThanks.waitForExistence(timeout: 5) { noThanks.tap() }
            let work = app.buttons["space-folder-Work"]
            XCTAssertTrue(work.waitForExistence(timeout: 5))
            XCTAssertEqual(work.value as? String, "Closed, star inside")
            XCTAssertEqual(app.buttons["space-folder-Ideas"].value as? String, "Closed, 💡 alone")
            work.tap()
            XCTAssertTrue(app.buttons["space-tab-Docs"].waitForExistence(timeout: 2))
            XCTAssertEqual(work.value as? String, "Open, star inside")
            keep("spaces-folder-icons-\(appearance)")
            app.terminate()
        }
    }

    /// A Space whose icon is a picture shows it in the bar, tinted as the Mac tints it, and a GitHub live folder wears
    /// GitHub's mark as on the Mac. The bar showed "•" for the picture and the folder was plain.
    func testPictureSpaceIconsAndLiveFolderIconsShowInTheSpaces() {
        for appearance in ["light", "dark"] {
            launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraDemoFolderIcons", "YES",
                    "-CraFolderGlyphReadout", "YES", "-CraAppearance", appearance])
            waitForPage("First")
            app.buttons["bar-tabs"].tap()
            XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
            app.buttons["bar-spaces"].tap()
            let noThanks = app.buttons["share-prompt-no-thanks"]
            if noThanks.waitForExistence(timeout: 5) { noThanks.tap() }
            let pulls = app.buttons["space-folder-Pull Requests"]
            XCTAssertTrue(pulls.waitForExistence(timeout: 5))
            XCTAssertEqual(pulls.value as? String, "Closed, cra.github inside")
            XCTAssertEqual(app.buttons["space-icon-Play"].value as? String, "picture, tinted")
            keep("spaces-live-folder-picture-icon-\(appearance)")
            app.terminate()
        }
    }

    // promise: #1446
    /// In dark mode the sheet is the Mac's sidebar on macOS Dark: the red one-colour Space's red over the dark
    /// material, top to bottom, with the Mac's text. It was Arc Search's fixed dark shade of the hue, the same
    /// lightness for every theme, so ink, muted and vivid themes all came out alike.
    func testTheDarkSheetIsTheMacsSidebarColour() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraDemoFolderIcons", "YES",
                "-CraSheetColourReadout", "YES", "-CraAppearance", "dark"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        if noThanks.waitForExistence(timeout: 5) { noThanks.tap() }
        let title = app.staticTexts["space-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        var red = SpaceTheme(colors: ["#E5383B"], intensity: 0.9, noise: 0, appearance: "light")
        red.solid = true
        let style = MobileSpaces.darkSheetStyle(theme: red)
        XCTAssertEqual(title.value as? String, "\(style.top) \(style.bottom) \(style.text)")
        keep("spaces-dark-sheet")
    }

    // promise: #885
    /// Twelve Spaces' icons are wider than a phone: the bar scrolls and the sheet stays on screen,
    /// its title at the 29 pt margin and its close button in the corner. The bar was a row that
    /// didn't scroll, so on an iPhone 13 mini with eight Spaces the whole sheet grew past both edges,
    /// cutting off the start of every row and the close button.
    func testManySpacesKeepTheSheetOnScreen() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraDemoSpaces", "10"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 5))
        noThanks.tap()
        let title = app.staticTexts["space-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        keep("many-spaces")
        let window = app.windows.firstMatch.frame
        XCTAssertEqual(title.frame.minX - window.minX, 29, accuracy: 2, "the title starts at the sheet's margin")
        let close = app.buttons["spaces-close"]
        XCTAssertTrue(close.exists)
        XCTAssertLessThanOrEqual(close.frame.maxX, window.maxX + 0.5, "the close button is on screen")
        XCTAssertGreaterThan(close.frame.minX, window.midX)
        let first = app.buttons["space-icon-Personal"]
        XCTAssertTrue(first.isHittable, "the open Space's icon is in view")
        XCTAssertGreaterThanOrEqual(first.frame.minX, window.minX)
        // The last Space, picked by swiping the pages, brings its icon into view.
        for _ in 0..<11 { app.swipeLeft() }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'Extra 10'")).firstMatch.waitForExistence(timeout: 3))
        sleep(1)
        let last = app.buttons["space-icon-Extra 10"]
        XCTAssertTrue(last.isHittable, "the open Space's icon scrolls into view")
        XCTAssertLessThanOrEqual(last.frame.maxX, window.maxX)
        XCTAssertEqual(title.frame.minX - window.minX, 29, accuracy: 2)
    }

    // promise: #670
    /// "Set up" on the share prompt opens the how-to sheet; closed, the Spaces are there and the
    /// prompt doesn't come back.
    func testTheSharePromptLeadsToTheHowTo() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let setUp = app.buttons["share-prompt-set-up"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 5))
        setUp.tap()
        XCTAssertTrue(app.staticTexts["share-guide-title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["share-guide-title"].label, "Save to Cra from any app")
        let share = app.buttons["share-guide-show"]
        XCTAssertTrue(share.exists)
        share.tap()
        closeShareSheet(openedFrom: share)
        app.buttons["share-guide-close"].tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        app.buttons["spaces-close"].tap()
        XCTAssertFalse(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 2))
        app.buttons["bar-spaces"].tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["share-prompt-set-up"].exists, "the prompt asks once")
    }

    // promise: #556
    /// The sheet reads the Mac's sidebar every time it opens, here taking 3 s. The first opening
    /// shows "Connecting" for it; a reopened sheet shows the Spaces it read at once (it showed the
    /// bright "Connecting" again on every reopen).
    func testAReopenedSpacesSheetShowsItsSpacesAtOnce() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraSyncDelay", "3"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        XCTAssertTrue(app.staticTexts["spaces-connecting"].waitForExistence(timeout: 2), "the first read is still on its way")
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 10))
        noThanks.tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        app.buttons["spaces-close"].tap()
        XCTAssertFalse(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 2))
        app.buttons["bar-spaces"].tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 1.5), "reopened, the Spaces show while they are read again")
        XCTAssertFalse(app.staticTexts["spaces-connecting"].exists)
        keep("spaces-reopened")
    }

    // promise: #556
    /// The tab row reads the Mac's Spaces as it comes up, so even the first opening shows them at
    /// once when that read is back.
    func testTheFirstSpacesOpeningAfterTheTabRowIsInstant() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraSyncDelay", "3"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        sleep(5)
        app.buttons["bar-spaces"].tap()
        XCTAssertTrue(app.buttons["share-prompt-no-thanks"].waitForExistence(timeout: 1.5), "the read ahead's Spaces show at once")
        XCTAssertFalse(app.staticTexts["spaces-connecting"].exists)
    }

    // promise: #465
    /// A sidebar.json as the Mac writes it into the sync folder shows its Spaces: dates as ISO 8601
    /// text (build 616 read them as numbers and showed "Sync with Cra for Mac"), and an item kind
    /// this build doesn't know (here an easel, from a newer Mac) leaves out only that item.
    /// `-CraSyncDir demo` builds its Spaces in memory, so it never reads a file.
    func testTheMacsSyncedFileShowsItsSpaces() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(Self.macSidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 5), "the Mac's file read as nothing synced")
        noThanks.tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["space-title"].firstMatch.label, "Work")
        XCTAssertTrue(app.buttons["space-folder-Projects"].exists)
        XCTAssertTrue(app.buttons["space-tab-Story"].exists)
        XCTAssertFalse(app.buttons["space-tab-Sketch"].exists, "the unknown easel and its tab are left out")
        keep("synced-file")
        app.buttons["space-tab-Inbox"].tap()
        waitForPage("Inbox")
    }

    // promise: #829
    /// Arc Search's pin menu: with the Mac's Spaces on the phone, Pin opens "Favorite in App", "Pin to Space:" and
    /// "Pin to Folder…". Picking a Space writes this phone's request beside the Mac's bundle (never the Mac's own
    /// files), the Spaces sheet shows the tab at once, and picking the checked Space again unpins it.
    func testPinningAPageToTheMacsSpace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sidebar = folder.appendingPathComponent("sidebar.json")
        try Data(Self.macSidebar.utf8).write(to: sidebar)
        let page = fixtureBase + "/plain"
        launch(["-CraOpenURL", page, "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("Plain HTTP Fixture")

        app.buttons["bar-menu"].tap()
        let pin = app.buttons["menu-tile-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        XCTAssertTrue(app.staticTexts["Pin to Space:"].waitForExistence(timeout: 5), "the pin menu lists the Mac's Spaces")
        XCTAssertTrue(app.buttons["Favorite in App"].exists)
        XCTAssertTrue(app.buttons["Pin to Folder…"].exists)
        keep("pin-menu")
        app.buttons["Work"].tap()
        let pinned = NSPredicate(format: "label == 'Pinned'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pinned, object: pin)], timeout: 5), .completed,
                       "the tile says the page is pinned")

        // This phone's file, beside the Mac's untouched sidebar.
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("phone-pins-") }
        XCTAssertEqual(files.count, 1, "one file, named by this phone")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let requests = try decoder.decode(PhonePins.self, from: Data(contentsOf: folder.appendingPathComponent(files[0]))).requests
        XCTAssertEqual(requests.map(\.action), [.pin])
        XCTAssertEqual(requests.first?.spaceID, UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        XCTAssertEqual(requests.first?.url, page)
        XCTAssertEqual(try String(contentsOf: sidebar, encoding: .utf8), Self.macSidebar, "the Mac's sidebar is never written")

        // The Spaces sheet shows it at the end of the pinned tabs before any Mac has looked.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 5))
        noThanks.tap()
        let row = app.buttons["space-tab-Plain HTTP Fixture"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the pin shows in the Space at once")
        XCTAssertGreaterThan(row.frame.minY, app.buttons["space-folder-Projects"].frame.minY, "after the Space's other pinned rows")
        keep("pinned-in-space")
        row.tap()
        waitForPage("Plain HTTP Fixture")

        // Picked again, the checked Space unpins it.
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Pinned")
        pin.tap()
        XCTAssertTrue(app.buttons["Work"].waitForExistence(timeout: 5))
        app.buttons["Work"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Pin'"), object: pin)],
                                      timeout: 5), .completed, "unpinned")
        let after = try decoder.decode(PhonePins.self, from: Data(contentsOf: folder.appendingPathComponent(files[0]))).requests
        XCTAssertEqual(after.map(\.action), [.unpin], "the waiting pin is taken back, and a Mac that made it is asked to unpin it")
        XCTAssertEqual(after.first?.tabID, requests.first?.id)
    }

    /// One site is pinned once, whatever its spelling: with localhost's page pinned, the same page at www.localhost shows
    /// Pinned, and Pin there takes the one pin away. Each spelling was pinned again and listed in the drawer.
    // promise: #1212
    func testASiteIsPinnedOnceWhateverItsSpelling() {
        let page = fixtureBase.replacingOccurrences(of: "127.0.0.1", with: "localhost") + "/plain"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Plain HTTP Fixture")
        app.buttons["bar-menu"].tap()
        let pin = app.buttons["menu-tile-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        XCTAssertEqual(pin.label, "Pinned")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))

        // The same page with www., in a new tab.
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(page.replacingOccurrences(of: "//localhost", with: "//www.localhost") + "\n")
        waitForPage("Plain HTTP Fixture")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Pinned", "the site is pinned already")
        keep("pinned-whatever-the-spelling")
        pin.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Pin'"), object: pin)],
                                      timeout: 5), .completed, "unpinned")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertFalse(app.staticTexts["menu-host"].waitForExistence(timeout: 2))
        // Gone from the drawer too: no copy left behind.
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(app.scrollViews["suggestion-list"].staticTexts["Plain HTTP Fixture"].exists, "no pin left for the site")
    }

    /// The Pin to Folder… menu lists the Space's folders and pins into the one picked.
    // promise: #829
    func testPinningAPageToAFolderOfTheMacsSpace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(Self.macSidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", fixtureBase + "/plain", "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("Plain HTTP Fixture")
        app.buttons["bar-menu"].tap()
        let pin = app.buttons["menu-tile-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        pin.tap()
        XCTAssertTrue(app.buttons["Pin to Folder…"].waitForExistence(timeout: 5))
        app.buttons["Pin to Folder…"].tap()
        XCTAssertTrue(app.buttons["Projects"].waitForExistence(timeout: 5), "the Space's folder (one Space: no Space step)")
        app.buttons["Projects"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Pinned'"), object: pin)],
                                      timeout: 5), .completed)
        let name = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasPrefix("phone-pins-") })
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let request = try XCTUnwrap(decoder.decode(PhonePins.self, from: Data(contentsOf: folder.appendingPathComponent(name))).requests.first)
        XCTAssertEqual(request.folderID, UUID(uuidString: "00000000-0000-0000-0000-0000000000B2"))
    }

    /// The Mac's sidebar.json, cut down: one Space with a pinned tab, a folder, an easel (an item
    /// kind newer than this build) and a Today tab, dates written the Mac's way.
    static let macSidebar = #"""
    {
      "version": 3,
      "spaceOrder": ["00000000-0000-0000-0000-00000000000A"],
      "spaces": [
        {"id": "00000000-0000-0000-0000-00000000000A", "title": "Work", "emoji": "", "symbol": "briefcase",
         "createdAt": "2026-11-17T09:00:00Z",
         "theme": {"colors": ["#A687C8", "#3A3660"], "intensity": 0.8, "noise": 0.1, "appearance": "auto"},
         "favoritesContainerID": "00000000-0000-0000-0000-0000000000F1",
         "pinnedContainerID": "00000000-0000-0000-0000-0000000000F2",
         "todayContainerID": "00000000-0000-0000-0000-0000000000F3"}
      ],
      "items": [
        {"id": "00000000-0000-0000-0000-0000000000F1", "children": [], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "data": {"container": {"_0": {"favorites": {"spaceID": "00000000-0000-0000-0000-00000000000A"}}}}},
        {"id": "00000000-0000-0000-0000-0000000000F2", "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "children": ["00000000-0000-0000-0000-0000000000B1", "00000000-0000-0000-0000-0000000000B2", "00000000-0000-0000-0000-0000000000E1"],
         "data": {"container": {"_0": {"pinned": {"spaceID": "00000000-0000-0000-0000-00000000000A"}}}}},
        {"id": "00000000-0000-0000-0000-0000000000F3", "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "children": ["00000000-0000-0000-0000-0000000000D1"],
         "data": {"container": {"_0": {"today": {"spaceID": "00000000-0000-0000-0000-00000000000A"}}}}},
        {"id": "00000000-0000-0000-0000-0000000000B1", "parentID": "00000000-0000-0000-0000-0000000000F2", "title": "Inbox",
         "children": [], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z", "pinnedAt": "2026-11-17T09:00:00Z",
         "data": {"tab": {"_0": {"url": "data:text/html,<title>Inbox</title><h1>Inbox</h1>",
                  "savedURL": "data:text/html,<title>Inbox</title><h1>Inbox</h1>", "savedTitle": "Inbox", "muted": false,
                  "timeLastActiveAt": "2026-11-17T10:00:00Z"}}}},
        {"id": "00000000-0000-0000-0000-0000000000B2", "parentID": "00000000-0000-0000-0000-0000000000F2", "title": "Projects",
         "children": ["00000000-0000-0000-0000-0000000000B3"], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "data": {"folder": {}}},
        {"id": "00000000-0000-0000-0000-0000000000B3", "parentID": "00000000-0000-0000-0000-0000000000B2",
         "children": [], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "data": {"tab": {"_0": {"url": "https://docs.example", "savedURL": "https://docs.example", "savedTitle": "Docs", "muted": false}}}},
        {"id": "00000000-0000-0000-0000-0000000000E1", "parentID": "00000000-0000-0000-0000-0000000000F2", "title": "Sketches",
         "children": ["00000000-0000-0000-0000-0000000000E3"], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "data": {"easel": {"_0": {"canvasID": "00000000-0000-0000-0000-0000000000E9"}}}},
        {"id": "00000000-0000-0000-0000-0000000000E3", "parentID": "00000000-0000-0000-0000-0000000000E1",
         "children": [], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "data": {"tab": {"_0": {"url": "https://sketch.example", "savedURL": "https://sketch.example", "savedTitle": "Sketch", "muted": false}}}},
        {"id": "00000000-0000-0000-0000-0000000000D1", "parentID": "00000000-0000-0000-0000-0000000000F3",
         "children": [], "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
         "data": {"tab": {"_0": {"url": "https://news.example/story", "savedURL": "https://news.example/story", "savedTitle": "Story", "muted": false}}}}
      ]
    }
    """#

    /// Without iCloud the Spaces view says where Spaces come from, and where the Mac's switch is.
    // promise: #897
    func testWithoutSyncTheSpacesViewExplains() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        // Arc Search's "Every tab, anywhere." card points at the Spaces button and opens the sheet.
        let card = app.buttons["sync-card-open"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        keep("sync-card")
        card.tap()
        XCTAssertTrue(app.staticTexts["sync-title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["sync-title"].label, "Sync with Cra for Mac")
        keep("sync-intro")
        app.buttons["sync-have-mac"].tap()
        XCTAssertTrue(app.staticTexts["sync-detail-title"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["sync-detail-title"].label, "Turn on Sync on your Mac")
        // Sync is on the Mac's first Settings tab, not General (#897).
        let steps = app.staticTexts["sync-detail-body"].label
        XCTAssertTrue(steps.contains("on its first tab (the one with your name), turn on Sync with iCloud"), steps)
        XCTAssertFalse(steps.contains("General"), steps)
        app.buttons["sync-go-back"].tap()
        app.buttons["sync-no-mac"].tap()
        XCTAssertTrue(app.staticTexts["Get Cra on your computer first"].waitForExistence(timeout: 3))
        keep("sync-no-mac")
        app.buttons["spaces-close"].tap()
        // Closed, the card stays away.
        let close = app.buttons["sync-card-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertFalse(card.waitForExistence(timeout: 1))
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(card.exists, "a closed card doesn't come back")
    }
}

final class FavoritesTests: BrowserTestCase {
    /// On a page titled "Starred", headed "Heading", pinned with the page menu's Pin tile ("Favorite in App" on the
    /// phone), the menu put away again. The title is nowhere in the page, so finding it means finding the favorite.
    private func launchOnAPinnedPage() {
        launch(["-CraOpenURL", "data:text/html,<meta name=viewport content='width=device-width'><title>Starred</title><h1>Heading</h1>", "-CraSearch", "NO"])
        waitForPage("Heading")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-pin"].waitForExistence(timeout: 5))
        app.buttons["menu-tile-pin"].tap()
        XCTAssertEqual(app.buttons["menu-tile-pin"].label, "Pinned")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
    }

    /// Taps the pinned page under the empty search field, and waits for it.
    private func tapThePinnedPage() {
        app.buttons["bar-search"].tap()
        let pinned = app.staticTexts["Starred"].firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        pinned.tap()
        waitForPage("Heading")
        sleep(1)
    }

    /// The pinned page shows under the empty search field, where a tap opens it.
    func testAFavoriteShowsUnderTheEmptySearchField() {
        launchOnAPinnedPage()
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Starred"].waitForExistence(timeout: 3), "the favorite is listed under the empty field")
        keep("favorites")
        app.textFields["search-field"].typeText("x")
        XCTAssertFalse(app.staticTexts["Starred"].waitForExistence(timeout: 1), "typing replaces the favorites with suggestions")
    }

    /// A pinned site tapped in the new tab drawer switches to the open tab showing it, rather than opening it again;
    /// tapped with that tab on screen, it opens in a new tab (asked for on 30 Nov 2026).
    func testAPinnedSiteSwitchesToItsOpenTabUnlessItIsOnScreen() {
        launchOnAPinnedPage()
        openTab("Second")
        // From Second: switches back to the pinned page's tab.
        tapThePinnedPage()
        // From that tab: opens it again in a new tab.
        tapThePinnedPage()
        app.buttons["bar-tabs"].tap()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        settle(cards.firstMatch)
        let titles = cards.allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }.map(\.label)
        XCTAssertEqual(titles, ["Second", "Starred", "Starred"], "switched to the first, then a new tab for the one on screen")
    }
}

final class VoiceSearchTests: BrowserTestCase {
    /// Holding the pill listens (here to a canned phrase), shows the words, and searches for
    /// them when the pill is let go.
    func testHoldingThePillSearchesForWhatWasSaid() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraFakeVoice", Self.page("Spoken")])
        waitForPage("First")
        app.buttons["bar-search"].press(forDuration: 3)
        waitForPage("Spoken")
        XCTAssertFalse(app.otherElements["voice-overlay"].exists)
    }
}

final class VoiceFromFieldTests: BrowserTestCase {
    /// The mic in the empty search field starts voice search; a tap ends it and searches.
    func testTheMicInTheFieldSearchesForWhatWasSaid() {
        launch(["-CraFakeVoice", Self.page("Spoken")])
        let mic = app.buttons["search-voice"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10))
        mic.tap()
        let overlay = app.otherElements["voice-overlay"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 5))
        sleep(2)
        overlay.tap()
        waitForPage("Spoken")
    }
}

final class OnboardingTests: BrowserTestCase {

    func testTheDemoPhoneMatchesTheScreen() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPads keep the phone mock")
        launch(["-CraOnboarding", "YES", "-CraFakeModel", "YES"])
        let next = app.buttons["onboarding-next"]
        let check = app.descendants(matching: .any)["onboarding-check"]

        func matches(_ step: String) {
            let mock = app.descendants(matching: .any).matching(identifier: "onboarding-mock").firstMatch
            XCTAssertTrue(mock.waitForExistence(timeout: 3), "\(step): mock appears")
            let window = app.windows.firstMatch.frame
            let isPhone = max(window.width, window.height) / min(window.width, window.height) >= 1.6
            let shape = isPhone ? "phone" : window.height > window.width ? "duoClosed" : "duoOpen"
            XCTAssertEqual(mock.value as? String, shape, "\(step): mock matches the screen shape")
            let aspect = isPhone ? 330.0 / 640 : window.width / window.height
            XCTAssertEqual(mock.frame.width / mock.frame.height / aspect, 1, accuracy: isPhone ? 0.01 : 0.02,
                           "\(step): mock \(mock.frame) aspect matches window \(window)")
        }

        XCTAssertTrue(next.waitForExistence(timeout: 10), "welcome: Next appears")
        next.tap()
        XCTAssertTrue(app.staticTexts["Meet your new favorite browser"].waitForExistence(timeout: 3), "meet: title appears")
        next.tap()
        XCTAssertTrue(app.buttons["onboarding-try"].waitForExistence(timeout: 3), "browse: Try appears")
        matches("browse")
        app.buttons["onboarding-try"].tap()
        XCTAssertTrue(check.waitForExistence(timeout: 5), "browse-done: check appears")
        next.tap()
        let page = app.descendants(matching: .any)["onboarding-pinch-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 3), "pinch: page appears")
        matches("pinch")
        page.pinch(withScale: 0.5, velocity: -1)
        XCTAssertTrue(check.waitForExistence(timeout: 5), "pinch-done: check appears")
        next.tap()
        XCTAssertTrue(app.buttons["icon-violet"].waitForExistence(timeout: 3), "icon: grid appears")
        next.tap()
        XCTAssertTrue(app.switches["onboarding-blocking"].waitForExistence(timeout: 3), "blocking: switch appears")
        matches("blocking")
        let mock = app.descendants(matching: .any).matching(identifier: "onboarding-mock").firstMatch
        if mock.value as? String != "phone" {
            XCTAssertLessThanOrEqual(next.frame.width, mock.frame.width + 1, "blocking: Next stays within the mock width")
            let toggle = app.switches["onboarding-blocking"].frame
            XCTAssertGreaterThanOrEqual(toggle.minX, mock.frame.minX + 1, "blocking: switch clears the left edge")
            XCTAssertLessThanOrEqual(toggle.maxX, mock.frame.maxX - 1, "blocking: switch clears the right edge")
            XCTAssertEqual((mock.frame.maxY - toggle.maxY) / mock.frame.height, 150.0 / 640, accuracy: 0.02,
                           "blocking: switch keeps the phone's proportional bottom offset")
            let article = app.descendants(matching: .any).matching(identifier: "onboarding-blocking-article").firstMatch
            if mock.value as? String == "duoOpen" {
                XCTAssertTrue(article.exists, "blocking: open page continues below the switch")
                XCTAssertGreaterThanOrEqual(article.frame.minY, toggle.maxY + 1, "blocking: article clears the switch")
                XCTAssertEqual(article.frame.maxY, mock.frame.maxY, accuracy: 1, "blocking: article reaches the clipped page edge")
            } else {
                XCTAssertFalse(article.exists, "blocking: closed page stays blank around Let's go")
            }
        }
    }
    func testEveryStepFitsTheScreen() {
        launch(["-CraOnboarding", "YES", "-CraFakeModel", "YES"])
        continueAfterFailure = true
        let next = app.buttons["onboarding-next"]
        let title = app.staticTexts["onboarding-title"]
        let check = app.descendants(matching: .any)["onboarding-check"]

        func fits(_ element: XCUIElement, step: String) {
            XCTAssertTrue(element.exists, "\(step): \(element.identifier) exists")
            let frame = element.frame
            let window = app.windows.firstMatch.frame
            XCTAssertGreaterThan(frame.width, 0, "\(step): \(element.identifier) has width")
            XCTAssertGreaterThan(frame.height, 0, "\(step): \(element.identifier) has height")
            XCTAssertGreaterThanOrEqual(frame.minX, window.minX - 0.5, "\(step): \(element.identifier) left \(frame)")
            XCTAssertGreaterThanOrEqual(frame.minY, window.minY - 0.5, "\(step): \(element.identifier) top \(frame)")
            XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 0.5, "\(step): \(element.identifier) right \(frame)")
            XCTAssertLessThanOrEqual(frame.maxY, window.maxY + 0.5, "\(step): \(element.identifier) bottom \(frame)")
        }

        func step(_ name: String, showsNext: Bool = true) {
            sleep(1)
            var frames = "\(name): window \(app.windows.firstMatch.frame)\n"
            let identifiers = ["onboarding-title", "onboarding-check", "onboarding-next", "icon-segments", "icon-midnight",
                               "icon-mono", "icon-violet", "onboarding-try", "onboarding-blocking", "onboarding-pinch-page",
                               "onboarding-step-skip", "onboarding-skip", "onboarding-howto"]
            for identifier in identifiers {
                let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
                if element.exists { frames += "\(identifier): \(element.frame)\n" }
            }
            let attachment = XCTAttachment(string: frames)
            attachment.name = "\(name).frames.txt"
            attachment.lifetime = .keepAlways
            add(attachment)
            fits(title, step: name)
            if check.exists { fits(check, step: name) }
            if showsNext { fits(next, step: name) }
        }

        XCTAssertTrue(next.waitForExistence(timeout: 10), "welcome: Next appears")
        step("welcome")
        next.tap()
        XCTAssertTrue(app.staticTexts["Meet your new favorite browser"].waitForExistence(timeout: 3), "meet: title appears")
        step("meet")
        next.tap()
        XCTAssertTrue(app.buttons["onboarding-try"].waitForExistence(timeout: 3), "browse: Try appears")
        step("browse", showsNext: false)
        let tryButton = app.buttons["onboarding-try"]
        XCTAssertLessThanOrEqual(tryButton.frame.maxY, next.frame.minY + 0.5, "browse: Try ends above Next")
        tryButton.tap()
        XCTAssertTrue(check.waitForExistence(timeout: 5), "browse-done: check appears")
        step("browse-done")
        next.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding-pinch-page"].waitForExistence(timeout: 3), "pinch: page appears")
        step("pinch", showsNext: false)
        app.descendants(matching: .any)["onboarding-pinch-page"].pinch(withScale: 0.5, velocity: -1)
        XCTAssertTrue(check.waitForExistence(timeout: 5), "pinch-done: check appears")
        step("pinch-done")
        next.tap()
        XCTAssertTrue(app.buttons["icon-violet"].waitForExistence(timeout: 3), "icon: grid appears")
        step("icon")
        for icon in ["segments", "midnight", "mono", "violet"] {
            let button = app.buttons["icon-\(icon)"]
            fits(button, step: "icon")
            XCTAssertLessThanOrEqual(button.frame.maxY, next.frame.minY + 0.5, "icon: \(icon) ends above Next")
        }
        next.tap()
        let blocking = app.switches["onboarding-blocking"]
        XCTAssertTrue(blocking.waitForExistence(timeout: 3), "blocking: switch appears")
        step("blocking")
        XCTAssertLessThanOrEqual(blocking.frame.maxY, next.frame.minY + 0.5, "blocking: switch ends above Next")
        blocking.switches.firstMatch.tap()
        next.tap()
        XCTAssertTrue(app.buttons["onboarding-skip"].waitForExistence(timeout: 4), "default: Skip appears")
        step("default")
        next.tap()
        XCTAssertTrue(app.staticTexts["onboarding-howto"].waitForExistence(timeout: 3), "how-to: sheet appears")
        step("how-to")
        app.buttons["onboarding-later"].tap()
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5), "finished: search appears")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "finished: keyboard appears")
    }

    /// At the largest text size every step's words wrap rather than cut off, and what doesn't fit above the buttons
    /// scrolls: the four cards, each step's title, and the last step's text above Set as Default and Skip.
    // promise: #1211
    func testTheLargestTextSizeWrapsAndScrolls() {
        launch(["-CraOnboarding", "YES", "-CraFakeModel", "YES",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let next = app.buttons["onboarding-next"]
        let title = app.staticTexts["onboarding-title"]
        let check = app.descendants(matching: .any)["onboarding-check"]
        let scroll = app.scrollViews["onboarding-scroll"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "welcome: Next appears")
        keep("xxxl-welcome")
        next.tap()

        // The four cards wrap and scroll; the last one comes up clear of Next.
        let last = app.staticTexts["Navigate faster"]
        XCTAssertTrue(app.staticTexts["Meet your new favorite browser"].waitForExistence(timeout: 3))
        keep("xxxl-meet")
        XCTAssertTrue(scroll.exists, "meet: the cards scroll")
        XCTAssertLessThanOrEqual(scroll.frame.maxY, next.frame.minY + 0.5, "meet: the cards end above Next")
        scroll.swipeUp(velocity: .fast)
        sleep(1)
        XCTAssertTrue(last.exists)
        XCTAssertLessThanOrEqual(last.frame.maxY, next.frame.minY + 0.5, "meet: the last card comes up above Next: \(last.frame)")
        keep("xxxl-meet-scrolled")
        next.tap()

        // A step's title keeps its lines: a one-line title at this size was cut off.
        func wraps(_ step: String) {
            XCTAssertGreaterThan(title.frame.height, 90, "\(step): the title wraps to more lines, not cut to one: \(title.frame)")
        }
        XCTAssertTrue(app.buttons["onboarding-try"].waitForExistence(timeout: 3))
        sleep(1)
        wraps("browse")
        keep("xxxl-browse")
        app.buttons["onboarding-try"].tap()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding-pinch-page"].waitForExistence(timeout: 3))
        sleep(1)
        wraps("pinch")
        keep("xxxl-pinch")
        app.descendants(matching: .any)["onboarding-pinch-page"].pinch(withScale: 0.5, velocity: -1)
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(app.buttons["icon-violet"].waitForExistence(timeout: 3))
        keep("xxxl-icon")
        next.tap()
        XCTAssertTrue(app.switches["onboarding-blocking"].waitForExistence(timeout: 3))
        sleep(1)
        wraps("blocking")
        keep("xxxl-blocking")
        next.tap()

        // The last step's words end above Set as Default and Skip, which grows to hold its two lines.
        let skip = app.buttons["onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 4))
        keep("xxxl-default")
        XCTAssertGreaterThan(next.frame.height, 60, "default: Set as Default Browser wraps in a taller button: \(next.frame)")
        XCTAssertTrue(scroll.exists, "default: the words scroll")
        XCTAssertLessThanOrEqual(scroll.frame.maxY, next.frame.minY + 0.5, "default: the words end above the buttons")
        scroll.swipeUp(velocity: .fast)
        sleep(1)
        let body = app.staticTexts["onboarding-body"]
        XCTAssertTrue(body.exists)
        XCTAssertLessThanOrEqual(body.frame.maxY, next.frame.minY + 0.5, "default: the text comes up above the buttons: \(body.frame)")
        keep("xxxl-default-scrolled")
        XCTAssertTrue(skip.isHittable)
    }

    /// First launch walks through Arc Search's steps; the blocking switch decides the global
    /// blockers, and afterwards the app is ready to type.
    func testOnboardingWalksThroughAndLeavesTheAppReadyToType() {
        launch(["-CraOnboarding", "YES", "-CraFakeModel", "YES"])
        let next = app.buttons["onboarding-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Get what you want twice as fast."].exists)
        keep("onboarding-welcome")
        next.tap()
        XCTAssertTrue(app.staticTexts["Meet your new favorite browser"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No more virtual dust bunnies"].exists)
        keep("onboarding-meet")
        next.tap()
        // The device can answer (the canned model), so Browse for Me gets its step: tried on a
        // phone first ("Try it!"), and Next comes once it has run.
        XCTAssertTrue(app.staticTexts["Let Cra search and summarize for you"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["things to do in paris"].exists)
        XCTAssertFalse(next.isHittable, "Next waits for the try")
        keep("onboarding-browse")
        app.buttons["onboarding-try"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding-check"].waitForExistence(timeout: 5))
        keep("onboarding-browse-done")
        next.tap()
        XCTAssertTrue(app.staticTexts["onboarding-title"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["onboarding-title"].label, "Pinch to summarize any web page")
        keep("onboarding-pinch")
        app.descendants(matching: .any)["onboarding-pinch-page"].pinch(withScale: 0.5, velocity: -1)
        XCTAssertTrue(app.descendants(matching: .any)["onboarding-check"].waitForExistence(timeout: 5), "a pinch summarizes the page")
        keep("onboarding-pinch-done")
        next.tap()
        XCTAssertTrue(app.staticTexts["Pick an icon for your home screen"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["icon-violet"].exists)
        keep("onboarding-icon")
        next.tap()
        XCTAssertTrue(app.staticTexts["Get what you need, without the noise"].waitForExistence(timeout: 3))
        XCTAssertEqual(next.label, "Let\u{2019}s go")
        app.switches["onboarding-blocking"].switches.firstMatch.tap()
        keep("onboarding-blocking")
        next.tap()
        // "Never see another ad.", then the inset sheet with the way to the default browser.
        XCTAssertTrue(app.buttons["onboarding-skip"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["onboarding-title"].label, "Never see another ad.")
        keep("onboarding-default")
        next.tap()
        XCTAssertTrue(app.staticTexts["onboarding-howto"].waitForExistence(timeout: 3))
        keep("onboarding-howto")
        app.buttons["onboarding-later"].tap()
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        keep("onboarding-after")
    }
}

final class PageBasicsTests: BrowserTestCase {
    // XCUITest drops quotes from launch arguments, so these pages are written without any.

    /// In dark mode a page that sets no colours of its own is white with black text, as in Safari
    /// and Arc Search. The web view used to be see-through over the black app background, which
    /// left such a page's black text on black.
    func testAPageWithoutColoursStaysWhiteInDarkMode() throws {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Plain</title><h1>Plain</h1>",
                "-CraSearch", "NO", "-CraAppearance", "dark"])
        waitForPage("Plain")
        keep("plain-page-dark")
        guard let capture = capture() else {
            throw XCTSkip("XCTest screen capture is blank on this display (iPhone Duo inner screen); the pixel check cannot judge Cra here")
        }
        let shot = capture.image
        guard let image = shot.cgImage, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return XCTFail("no screenshot")
        }
        // The middle of the screen, well clear of the heading and the bar.
        let x = image.width / 2, y = image.height / 2
        let offset = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
        let brightness = (Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2])) / 3
        XCTAssertGreaterThan(brightness, 200, "the page is white, not the app's black")
    }

    // promise: #2245
    /// A link to a Wallet pass named without .pkpass: the pass is known by its type, so it lands as a .pkpass. The pass is
    /// unsigned (only Apple's certificate chain signs one Wallet takes), so it can't go to the Add Pass sheet and is
    /// announced instead, still in Downloads. A real pass going straight to the sheet is on the release checklist.
    func testAWalletPassIsKnownByItsTypeAndAnUnsignedOneIsStillKept() {
        let page = "data:text/html,<meta name=viewport content=width=device-width><title>Check In</title><h1>Check In</h1>"
            + "<a href=data:application/vnd.apple.pkpass;base64,UEsDBBQAAAAAAKailF1E0uIDEwAAABMAAAAJAAAAcGFzcy5qc29ueyJmb3JtYXRWZXJzaW9uIjoxfVBLAQIUAxQAAAAAAKailF1E0uIDEwAAABMAAAAJAAAAAAAAAAAAAACAAQAAAABwYXNzLmpzb25QSwUGAAAAAAEAAQA3AAAAOgAAAAAA download=boardingpass style=font-size:40px>Add to Wallet</a>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Check In")
        app.webViews.links["Add to Wallet"].tap()
        let toast = app.buttons["download-toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 10), "a pass Wallet can't take is announced, not lost")
        // A run before may have left one, so this one may be numbered.
        XCTAssertTrue(toast.label.contains("boardingpass") && toast.label.hasSuffix(".pkpass"), toast.label)
        keep("wallet-pass-unsigned")
    }

    // promise: #2282
    /// A link to a bundle of Wallet passes (application/vnd.apple.pkpasses, a zip with one pass per passenger), as an
    /// airline's "Add all to Apple Wallet" serves: both passes come out of it into one Add Passes sheet, as in Safari.
    /// Cra only previewed the bundle. Wallet takes only passes Apple's chain signed, so `-CraFakeWallet` stands an alert
    /// in for the sheet that says how many passes it got; a real bundle going to Wallet is on the release checklist.
    func testABundleOfWalletPassesFromThePageGoesToOneAddPassesSheet() {
        let page = "data:text/html,<meta name=viewport content=width=device-width><title>Trip</title><h1>Trip</h1>"
            + "<a href=data:application/vnd.apple.pkpasses;base64,UEsDBBQAAAAAAAAAIQBci3k9JAAAACQAAAARAAAAcGFzc2VuZ2VyMS5wa3Bhc3NQQVNTIE9ORSBQQVNTIE9ORSBQQVNTIE9ORSBQQVNTIE9ORSBQSwMEFAAAAAgAAAAhACfYINEQAAAAaAEAABYAAABsZWdzL3Bhc3NlbmdlcjIucGtwYXNzC3AMDlYICfdXCBhl0JIBAFBLAwQUAAAAAAAAACEA3o9Jzw0AAAANAAAAHAAAAF9fTUFDT1NYLy5fcGFzc2VuZ2VyMS5wa3Bhc3NyZXNvdXJjZSBmb3JrUEsDBBQAAAAAAAAAIQD1TISlCgAAAAoAAAAKAAAAcmVhZG1lLnR4dG5vdCBhIHBhc3NQSwECFAMUAAAAAAAAACEAXIt5PSQAAAAkAAAAEQAAAAAAAAAAAAAAgAEAAAAAcGFzc2VuZ2VyMS5wa3Bhc3NQSwECFAMUAAAACAAAACEAJ9gg0RAAAABoAQAAFgAAAAAAAAAAAAAAgAFTAAAAbGVncy9wYXNzZW5nZXIyLnBrcGFzc1BLAQIUAxQAAAAAAAAAIQDej0nPDQAAAA0AAAAcAAAAAAAAAAAAAACAAZcAAABfX01BQ09TWC8uX3Bhc3NlbmdlcjEucGtwYXNzUEsBAhQDFAAAAAAAAAAhAPVMhKUKAAAACgAAAAoAAAAAAAAAAAAAAIAB3gAAAHJlYWRtZS50eHRQSwUGAAAAAAQABAAFAQAAEAEAAAAA download=trip style=font-size:40px>Add all to Wallet</a>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO", "-CraFakeWallet", "YES"])
        waitForPage("Trip")
        app.webViews.links["Add all to Wallet"].tap()
        XCTAssertTrue(app.alerts["Add 2 Passes"].waitForExistence(timeout: 10),
                      "the bundle's two passes, one stored and one deflated, go to one sheet, not a preview")
        XCTAssertFalse(app.buttons["download-toast"].exists, "offered to Wallet, not only announced")
        keep("wallet-passes-sheet")
        app.alerts["Add 2 Passes"].buttons["Cancel"].tap()
    }

    /// A download link saves the file, says so above the bar, and lists it under Settings ▸ Downloads;
    /// downloading it again keeps both, the second one numbered.
    func testADownloadIsSavedAnnouncedAndListed() {
        let page = "data:text/html,<meta name=viewport content=width=device-width><title>Files</title><h1>Files</h1>"
            + "<a href=data:text/plain,hello download=hello.txt style=font-size:40px>Get file</a>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Files")
        app.webViews.links["Get file"].tap()
        let toast = app.buttons["download-toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 10))
        XCTAssertTrue(toast.label.contains("hello"))
        keep("download-toast")
        // The first announcement goes (4 s and its fade) before the second download, so the next check sees a new one.
        XCTAssertTrue(toast.waitForNonExistence(timeout: 10), "the announcement goes by itself")
        app.webViews.links["Get file"].tap()
        XCTAssertTrue(app.buttons["download-toast"].waitForExistence(timeout: 10))
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        app.buttons["settings-downloads"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'download-row-hello'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        // The simulator's Downloads folder outlives a run, so a run before may have left hello.txt and numbered copies:
        // the number is whatever is free, not always 2.
        let names = rows.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(names).count, 2, "the second copy is numbered, not written over the first: \(names)")
        XCTAssertTrue(names.contains { $0.range(of: #"^download-row-hello [0-9]+\.txt$"#, options: .regularExpression) != nil }, "\(names)")
        keep("downloads")
    }

    /// A page's alert shows with its message and goes away on OK; the tap that raised it went
    /// through the browser's own swipe and pinch recognizers to the page.
    func testAPagesAlertShows() {
        let page = "data:text/html,<meta name=viewport content=width=device-width><title>Dialogs</title><h1>Dialogs</h1>"
            + "<button onclick=alert(1234) style=font-size:40px>Say hi</button>"
        launch(["-CraOpenURL", page, "-CraSearch", "NO"])
        waitForPage("Dialogs")
        app.webViews.buttons["Say hi"].tap()
        XCTAssertTrue(app.alerts.staticTexts["1234"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1))
    }
}

final class EmptyHomeTests: BrowserTestCase {
    /// With no tabs the search sheet can still be put away: what is left is the empty home
    /// screen, whose logo spins when it is flicked, and the pill brings the sheet back.
    func testTheEmptyHomeScreenHasALogoThatSpins() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .fast, thenHoldForDuration: 0)
        let logo = app.images["logo"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["bar-search"].exists)
        // The dots are the home from the first launch, with no setting turned on (Victor, 25 Nov 2026).
        XCTAssertTrue(app.staticTexts["Tap to search"].exists)
        XCTAssertTrue(app.otherElements["dot-field"].exists)
        XCTAssertEqual(logo.value as? String, "0.0 turns")
        // A flick across its right-hand side, downwards: clockwise.
        let from = logo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.2))
        from.press(forDuration: 0.05, thenDragTo: logo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)), withVelocity: .fast, thenHoldForDuration: 0)
        keep("empty-home")
        XCTAssertNotEqual(logo.value as? String, "0.0 turns")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    /// With no tabs open the home showed the tab stack and the page menu, and the tab button put a blank row over the
    /// logo. The home is the empty tab row instead: the logo, which still spins, with Spaces, the plus and Settings.
    func testWithNoTabsTheHomeIsTheEmptyTabRow() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .fast, thenHoldForDuration: 0)
        let logo = app.images["logo"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["bar-settings"].exists)
        XCTAssertTrue(app.buttons["bar-search"].exists)
        XCTAssertFalse(app.buttons["bar-tabs"].exists, "no tab stack with no tabs")
        XCTAssertFalse(app.buttons["bar-menu"].exists, "no page menu with no page")
        let from = logo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.2))
        from.press(forDuration: 0.05, thenDragTo: logo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)), withVelocity: .fast, thenHoldForDuration: 0)
        keep("empty-home-tab-row")
        XCTAssertNotEqual(logo.value as? String, "0.0 turns")
        // App Settings opens from the home's gear, and the home is still there behind it. The dots are the home's
        // only look, so there is no Rippling Dots switch (Victor, 25 Nov 2026).
        app.buttons["bar-settings"].tap()
        let toggle = app.switches["setting-keyboard-on-launch"]
        scrollUntilHittable(toggle)
        XCTAssertTrue(toggle.isHittable)
        XCTAssertFalse(app.switches["setting-home-dots"].exists)
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["bar-tabs"].exists)
    }

    // promise: #1189
    /// The first run opens on the home screen with the drawer up. The status bar's text was white there, as over a page
    /// pushed back onto black, but the light home has no page behind it: the time and battery all but vanished. It is
    /// black on the light home now; over a pushed-back page, even a white one, it is still white.
    func testTheFirstRunHomeKeepsDarkStatusBarTextUnderTheDrawer() {
        launch(["-CraAppearance", "light", "-CraTraceNewTabDrawer", "YES"])
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 10))
        waitForTrace("the drawer is up over the light home") { $0.contains("field 1.00") }
        waitForTrace("dark text on the light home") { $0.contains("status dark") }
        keep("first-run-status-bar")

        launch(["-CraOpenURL", Self.page("First", color: "white"), "-CraSearch", "NO", "-CraAppearance", "light",
                "-CraTraceNewTabDrawer", "YES"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        waitForTrace("the drawer is up over the pushed-back page") { $0.contains("field 1.00") }
        waitForTrace("white text over the pushed-back page") { $0.contains("status light") }
    }

    /// The empty home is a field of dots under the logo (PR #708; a setting from 23 Nov 2026, the only look since
    /// Victor's 25 Nov) that sends a ring out wherever it is tapped, with "Tap to search" over the pill; the pill
    /// still brings the sheet back.
    func testRipplingDotsAreTheEmptyHome() {
        rippleDots(appearance: "light")
    }

    /// The same in dark mode: the near-black backdrop under the dots.
    func testRipplingDotsInDarkMode() {
        rippleDots(appearance: "dark")
    }

    private func rippleDots(appearance: String) {
        // One page; closing that last tab from the tab row leaves the empty home screen, with no setting changed.
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraAppearance", appearance])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        settle(card)
        card.swipeUp(velocity: .fast)
        // The last tab gone, the sheet comes up ready to type (as without the dots); put away, the home is left.
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.staticTexts["Tap to search"].waitForExistence(timeout: 5))
        let logo = app.images["logo"]
        XCTAssertTrue(logo.waitForExistence(timeout: 5), "the logo stays over the dots")
        let dots = app.otherElements["dot-field"]
        XCTAssertTrue(dots.exists)
        XCTAssertTrue(app.buttons["bar-search"].exists)
        XCTAssertEqual(dots.value as? String, "0 rings")
        dots.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.2)).tap()
        dots.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75)).press(forDuration: 0.5)
        XCTAssertEqual(dots.value as? String, "2 rings")
        keep("empty-home-dots-\(appearance)")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "tapping the dots doesn't open the search")
        // No tabs open: the bar is the empty tab row's, Spaces and Settings, not the tab stack and the menu.
        XCTAssertTrue(app.buttons["bar-spaces"].exists && app.buttons["bar-settings"].exists)
        XCTAssertFalse(app.buttons["bar-tabs"].exists || app.buttons["bar-menu"].exists)
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }
}

final class SiteMatchTests: BrowserTestCase {
    // promise: #650
    func testSyncedSpaceSitesShowTheirPlaceAndOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(SpacesTests.macSidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        field.typeText("docs")
        let docs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES 'suggestion-[0-9]+'"))
            .containing(.staticText, identifier: "Docs").firstMatch
        XCTAssertTrue(docs.waitForExistence(timeout: 10))
        XCTAssertTrue(docs.staticTexts["Pinned in Work"].exists)
        app.buttons["search-clear"].tap()
        field.typeText("story")
        let story = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES 'suggestion-[0-9]+'"))
            .containing(.staticText, identifier: "Story").firstMatch
        // The Mac's Today tabs come too, saying so (Victor, 20 Nov).
        XCTAssertTrue(story.waitForExistence(timeout: 10))
        XCTAssertTrue(story.staticTexts["Today in Work"].exists)
        app.buttons["search-clear"].tap()
        field.typeText("docs")
        XCTAssertTrue(docs.waitForExistence(timeout: 5))
        keep("space-site-match")
        docs.tap()
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["tab-card-2"].exists)
        XCTAssertEqual(app.buttons["tab-card-1"].label, "docs.example")
    }

    // promise: #650
    func testPhoneSiteWinsOverSyncedSpace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(SpacesTests.macSidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", "http://docs.example/", "-CraSearch", "NO", "-CraSyncDir", folder.path])
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 10))
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText("docs")
        let list = app.scrollViews["suggestion-list"]
        XCTAssertTrue(list.staticTexts["docs.example"].waitForExistence(timeout: 10))
        XCTAssertEqual(list.staticTexts.matching(identifier: "docs.example").count, 1)
        XCTAssertFalse(list.staticTexts["Docs"].exists)
        XCTAssertFalse(list.staticTexts["Pinned in Work"].exists)
    }

    /// A page the phone has open comes up as a row when its address is typed, above the typed
    /// text, and a tap on it opens it. The address never loads (`.invalid`), so no network.
    func testAnOpenPageIsOfferedWhenItsAddressIsTyped() {
        launch(["-CraOpenURL", "http://sitematch.invalid/", "-CraSearch", "NO"])
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 10))
        sleep(2)
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        app.textFields["search-field"].typeText("sitem")
        let row = app.descendants(matching: .any)["suggestion-0"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.staticTexts["sitematch.invalid"].waitForExistence(timeout: 3), "the open page leads the list")
        XCTAssertTrue(app.descendants(matching: .any)["suggestion-1"].staticTexts["sitem"].exists, "the typed text follows it")
        keep("site-match")
    }
}

final class BrowseToggleTests: BrowserTestCase {
    /// A Browse for Me page has the switch with its own side on; the engine's side opens the
    /// search engine's results for the same query in the tab, and Browse for Me brings the page
    /// back without reading the sites again. Needs the network for the engine's results.
    func testTheSwitchMovesBetweenBrowseForMeAndTheSearchEngine() {
        launch(["-CraFakeModel", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 15))
        let browse = app.buttons["toggle-browse"]
        let engine = app.buttons["toggle-engine"]
        XCTAssertTrue(browse.waitForExistence(timeout: 5), "the switch shows on a Browse for Me page")
        XCTAssertTrue(browse.isSelected)
        XCTAssertEqual(engine.label, "Google")
        keep("browse-toggle")
        engine.tap()
        let engineOn = NSPredicate(format: "isSelected == true")
        expectation(for: engineOn, evaluatedWith: engine)
        waitForExpectations(timeout: 25)
        keep("browse-toggle-engine")
        browse.tap()
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 5), "the page comes back from the cache")
        XCTAssertFalse(app.staticTexts["browse-reading"].exists, "nothing is read again")
        XCTAssertTrue(browse.isSelected)
    }

    /// Closing the tab took its page away but left the switch over the empty home.
    func testClosingTheTabTakesItsSwitchAway() {
        launch(["-CraFakeModel", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 15))
        let browse = app.buttons["toggle-browse"]
        XCTAssertTrue(browse.waitForExistence(timeout: 5))
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        settle(card)
        card.swipeUp(velocity: .fast)
        // The last tab gone, the sheet comes up; put away, it leaves the empty home, without the switch.
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.images["logo"].waitForExistence(timeout: 5))
        keep("browse-toggle-tab-closed")
        XCTAssertFalse(browse.exists, "the closed tab's switch went with it")
    }

    /// "Browse for Me" picked as the search engine: Go makes a Browse for Me page instead of
    /// opening the engine's results.
    func testBrowseForMeCanBeTheSearchEngine() {
        launch(["-CraFakeModel", "YES", "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        // The row's identifier lands on its menu's button (and its label and icon).
        let menu = app.buttons["setting-search-engine"]
        scrollUntilHittable(menu)
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(menu.label, "Google")
        menu.tap()
        let choice = app.buttons["Browse for Me"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the menu offers Browse for Me")
        choice.tap()
        expectation(for: NSPredicate(format: "label == 'Browse for Me'"), evaluatedWith: menu)
        waitForExpectations(timeout: 5)
        keep("search-engine-browse")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        app.buttons["tab-card-0"].tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText("pizza ovens\n")
        XCTAssertTrue(app.staticTexts["browse-reading"].waitForExistence(timeout: 8), "Go made a Browse for Me page")
        XCTAssertTrue(app.webViews.staticTexts["About pizza ovens"].waitForExistence(timeout: 15))
    }

    /// Selected text on a page has "Browse for Me" in its edit menu, which makes a page about it.
    func testSelectedTextCanBeBrowsedFor() {
        launch(["-CraFakeModel", "YES", "-CraOpenURL", Self.page("Ovens"), "-CraSearch", "NO"])
        waitForPage("Ovens")
        app.webViews.staticTexts["Ovens"].press(forDuration: 1.2)
        sleep(1)
        // A tap on the selection brings up its edit menu.
        if !app.menuItems["Copy"].exists { app.webViews.staticTexts["Ovens"].tap() }
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 3), "the edit menu is up")
        keep("selection-menu")
        let item = app.menuItems["Browse for Me"]
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the edit menu offers Browse for Me")
        item.tap()
        XCTAssertTrue(app.staticTexts["browse-query"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["browse-query"].label, "Ovens")
    }
}

final class ShareExtensionTests: BrowserTestCase {
    /// A link the share extension saved for Tabs joins the tab row behind the page on screen.
    func testALinkSavedForTabsJoinsTheRow() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraFakeShare", "https://saved.invalid/page"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5), "the saved link is a second tab")
        XCTAssertEqual(app.buttons["tab-card-1"].label, "Shared page")
    }

    // promise: #829
    /// A link the share sheet saved to one of the Mac's Spaces is pinned there as the pin menu does: this phone's
    /// request beside the Mac's bundle, and the tab in the Space's sheet; it doesn't open as a tab here.
    func testALinkSavedToAMacSpaceIsPinnedThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(SpacesTests.macSidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path,
                "-CraFakeShare", "https://saved.invalid/page", "-CraFakeShareTo", "space:00000000-0000-0000-0000-00000000000A"])
        waitForPage("First")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var requests: [PhonePins.Request] = []
        for _ in 0..<20 where requests.isEmpty {
            if let name = try FileManager.default.contentsOfDirectory(atPath: folder.path).first(where: { $0.hasPrefix("phone-pins-") }),
               let data = try? Data(contentsOf: folder.appendingPathComponent(name)) {
                requests = (try? decoder.decode(PhonePins.self, from: data).requests) ?? []
            }
            if requests.isEmpty { usleep(250_000) }
        }
        XCTAssertEqual(requests.map(\.url), ["https://saved.invalid/page"], "the link is a pin request for the Mac")
        XCTAssertEqual(requests.first?.spaceID, UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tab-card-1"].exists, "not a tab on the phone")
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 5))
        noThanks.tap()
        XCTAssertTrue(app.buttons["space-tab-Shared page"].waitForExistence(timeout: 5), "pinned in the Space")
    }

    /// One saved for Favorites shows under the empty search field.
    func testALinkSavedForFavoritesShowsUnderTheSearchField() {
        launch(["-CraFakeShare", "https://saved.invalid/page", "-CraFakeShareTo", "favorites"])
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Shared page"].waitForExistence(timeout: 5))
    }

    // promise: #829
    /// The extension itself, from the page menu's share sheet: "Saved", the place picker, Done.
    func testTheShareSheetSavesThroughTheExtension() {
        // A page that loads (the network is needed): the share sheet shares the page's address.
        launch(["-CraOpenURL", "https://example.com/", "-CraSearch", "NO"])
        XCTAssertTrue(app.buttons["bar-menu"].waitForExistence(timeout: 10))
        sleep(6)
        app.buttons["bar-menu"].press(forDuration: 1.2)
        let cra = app.collectionViews.cells.matching(NSPredicate(format: "label == 'Cra'")).firstMatch
        if !cra.waitForExistence(timeout: 8) {
            keep("share-sheet")
            XCTFail(app.debugDescription)
            return
        }
        cra.tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 8))
        keep("share-saved")
        // #829: the place says it's the iPhone's, not a Mac Space.
        let place = app.buttons["share-destination"]
        XCTAssertTrue(place.label.contains("iPhone"), "the picker names the iPhone: \(place.label)")
        app.buttons["share-done"].tap()
        sleep(1)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 10))
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5), "the shared link came back as a tab")
    }
}

final class TranslateTests: BrowserTestCase {
    /// Translate turns the page into the phone's language (capitals stand in, no model) and the
    /// row becomes "Show Original", which puts the page's words back.
    func testTranslateAndShowOriginal() {
        launch(["-CraOpenURL", Self.page("Bonjour"), "-CraSearch", "NO", "-CraFakeTranslate", "YES"])
        waitForPage("Bonjour")
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-displayOptions"].tap()
        let row = app.buttons["menu-row-translate"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "Translate")
        row.tap()
        keep("translated")
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-displayOptions"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "Show Original")
        row.tap()
        sleep(1)
        app.buttons["bar-menu"].tap()
        app.buttons["menu-row-displayOptions"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "Translate")
    }
}

final class SuggestionScrollTests: BrowserTestCase {
    /// Scrolling the suggestions up brings each one into the field; back at the top the field
    /// shows what was typed, and Go searches for what the field shows.
    func testScrollingTheSuggestionsPutsEachInTheField() {
        launch(["-CraFakeSuggestions", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("ovens")
        XCTAssertTrue(app.descendants(matching: .any)["suggestion-9"].waitForExistence(timeout: 5), "ten rows are listed")
        let list = app.scrollViews["suggestion-list"]
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        start.press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        let value = field.value as? String ?? ""
        XCTAssertTrue(value.hasPrefix("ovens "), "a suggestion is in the field: \(value)")
        keep("suggestion-scroll")
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0)), withVelocity: .fast, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertEqual(field.value as? String, "ovens", "back at the top, what was typed")
    }
}

final class SuggestionSteadyTests: BrowserTestCase {
    // promise: #1940
    /// With the engine slow to answer (two seconds here), a keystroke keeps the completions that still fit the text
    /// instead of emptying them until it answers, and a backspace shows the answer for the shorter text at once.
    func testTheCompletionsStayWhileTheEngineAnswers() {
        launch(["-CraFakeSuggestions", "YES", "-CraFakeSuggestionsDelay", "2"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("oven")
        let fits = app.staticTexts["ovens 1"]
        XCTAssertTrue(fits.waitForExistence(timeout: 8), "the engine's answer for oven")
        field.typeText("s")
        usleep(500_000)
        XCTAssertTrue(fits.exists, "ovens 1 still fits ovens: it stays while the engine is asked")
        keep("suggestions stay while typing")
        XCTAssertTrue(app.staticTexts["ovenss 1"].waitForExistence(timeout: 6), "the answer for ovens")
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(fits.waitForExistence(timeout: 1), "oven's answer again at once, not asked again")
    }
}

final class AppLinkTests: BrowserTestCase {
    /// With links going to native apps (the default), a tapped link that no app claims still
    /// loads in Cra. Needs the network for example.com.
    func testALinkNoAppClaimsLoadsHere() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><a/href=https://example.com/>Go/there</a>", "-CraSearch", "NO"])
        let link = app.webViews.links.firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        sleep(6)
        // The page menu names the page's site (the web view's own text isn't always readable here).
        app.buttons["bar-menu"].tap()
        let host = app.staticTexts["menu-host"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        XCTAssertEqual(host.label, "example.com", "the link loaded in the browser")
    }
}

final class WidgetGuideTests: BrowserTestCase {
    /// App Settings ▸ Add Widget walks through Arc Search's three steps and closes on Done!.
    func testTheWidgetGuideWalksThroughItsSteps() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let row = app.buttons["setting-add-widget"]
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
        // Further down the list.
        scrollUntilHittable(row)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let title = app.staticTexts["widget-guide-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Bring Cra to your home screen")
        keep("widget-guide-1")
        app.buttons["widget-guide-next"].tap()
        sleep(2)
        // The whole sentence: a prefix let the italic word's debug dump through (Discussion #240).
        XCTAssertEqual(title.label, "Start by holding anywhere on your home screen")
        keep("widget-guide-2")
        app.buttons["widget-guide-next"].tap()
        sleep(3)
        XCTAssertTrue(title.label.hasPrefix("Tap ") && title.label.hasSuffix(" Edit and select Add Widget"), title.label)
        XCTAssertFalse(title.label.contains("("), "the hand is drawn, not described: \(title.label)")
        keep("widget-guide-3")
        app.buttons["widget-guide-next"].tap()
        XCTAssertFalse(title.waitForExistence(timeout: 2), "Done! closes the guide")
    }
}

final class AppIconDockTests: BrowserTestCase {
    // promise: #686
    func testChangeIconQuickActionOpensTallOnIPadAndHalfOnIPhone() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraShortcut", "change-icon"])
        let navigationBar = app.navigationBars["App Icon"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 5))
        for icon in ["segments", "midnight", "mono", "violet"] {
            XCTAssertTrue(app.buttons["icon-\(icon)"].exists, icon)
        }
        keep("app-icon-picker-open")
        if MobileScreenClass.of(size: app.frame.size, isPad: UIDevice.current.userInterfaceIdiom == .pad).opensSheetsFull {
            XCTAssertLessThan(navigationBar.frame.minY, app.frame.height / 3,
                              "the App Icon picker opened as a short card on a pad or wide screen")
        } else {
            XCTAssertGreaterThan(navigationBar.frame.minY, app.frame.height * 0.4,
                                 "the App Icon picker did not open at medium height on a phone screen")
        }
    }

    /// On iPad the Change App Icon picker shows its icons at an iPhone's size, two to a row: its grid once
    /// stretched to the wide sheet, so the icons grew past 250 pt and the second row was cut off. The first rows
    /// show whole, and the last icon scrolls into view.
    func testIconPickerFitsEveryIconOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the iPhone opens the picker as a half sheet")
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraShortcut", "change-icon"])
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 5))
        sleep(1)
        let sheet = app.scrollViews.firstMatch.frame
        for icon in ["segments", "midnight", "mono", "violet"] {
            let frame = app.buttons["icon-\(icon)"].frame
            XCTAssertTrue(sheet.contains(frame), "\(icon) at \(frame) is cut off by the picker \(sheet)")
            XCTAssertLessThanOrEqual(frame.width, 200, "\(icon) grew to the iPad sheet's width")
        }
        keep("app-icon-picker-ipad")
        let last = app.buttons["icon-landscape"]
        for _ in 0..<8 where !(last.exists && sheet.contains(last.frame)) { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(last.exists && sheet.contains(last.frame), "the last icon never scrolled into the picker \(sheet)")
    }

    /// Arc's icon set with Cra's C (Provok's, in the Mac's Settings ▸ Icon since 23 Nov 2026) is on the iPhone too,
    /// asked for on X by Chanan Krivisky: the App Icon picker shows all of it after Cra's own four, and picking one
    /// changes the app's icon. The picker marks what iOS reports, so after a relaunch Candy is still the one marked.
    /// The grid is lazy, so it scrolls to an icon before looking for it.
    func testArcIconSetChangesTheAppIcon() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraShortcut", "change-icon"])
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 5))
        keep("app-icon-picker-arc-set")
        for icon in ["original", "candy", "hologram", "neon", "fluted-glass", "schoolbook", "colorful", "canary", "early-birds",
                     "arcade", "landscape"] {
            XCTAssertTrue(reveal(icon, down: true), "\(icon) is in the picker")
        }
        keep("app-icon-picker-arc-set-end")
        XCTAssertTrue(reveal("candy", down: false))
        app.buttons["icon-candy"].tap()
        acknowledgeIconChange()
        XCTAssertTrue(app.buttons["icon-candy"].isSelected, "Candy is marked once picked")

        app.terminate()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraShortcut", "change-icon"])
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["icon-segments"].isSelected)
        XCTAssertTrue(reveal("candy", down: true))
        XCTAssertTrue(app.buttons["icon-candy"].isSelected, "iOS kept Candy as the app's icon")
        keep("app-icon-picker-candy")

        // Back to the app's own icon, so other tests start from it.
        XCTAssertTrue(reveal("segments", down: false))
        app.buttons["icon-segments"].tap()
        acknowledgeIconChange()
        XCTAssertTrue(app.buttons["icon-segments"].isSelected)
    }

    /// Midnight, Mono, Violet and Original are Icon Composer icons on the iPhone (GitHub #1399), and iOS has to find
    /// each in the app as an alternate icon. The picker marks what iOS reports, so an icon marked after its pick is one
    /// iOS took, and Original still marked after a relaunch is the one it kept.
    // promise: #1399
    func testLayeredIconsArePickedAsTheAppIcon() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraShortcut", "change-icon"])
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 5))
        for icon in ["midnight", "mono", "violet", "original"] {
            XCTAssertTrue(reveal(icon, down: true), "\(icon) is in the picker")
            app.buttons["icon-\(icon)"].tap()
            acknowledgeIconChange()
            XCTAssertTrue(app.buttons["icon-\(icon)"].isSelected, "\(icon) is marked once picked")
        }

        app.terminate()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraShortcut", "change-icon"])
        XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["icon-segments"].isSelected)
        XCTAssertTrue(reveal("original", down: true))
        XCTAssertTrue(app.buttons["icon-original"].isSelected, "iOS kept Original as the app's icon")
        keep("app-icon-picker-original")

        // Back to the app's own icon, so other tests start from it.
        XCTAssertTrue(reveal("segments", down: false))
        app.buttons["icon-segments"].tap()
        acknowledgeIconChange()
        XCTAssertTrue(app.buttons["icon-segments"].isSelected)
    }

    /// Scrolls the App Icon picker down (or back up) until the icon is on screen to tap.
    private func reveal(_ icon: String, down: Bool) -> Bool {
        let button = app.buttons["icon-\(icon)"]
        let grid = app.scrollViews.firstMatch
        for _ in 0..<8 where !(button.exists && button.isHittable) {
            if down { grid.swipeUp(velocity: .slow) } else { grid.swipeDown(velocity: .slow) }
        }
        return button.exists && button.isHittable
    }

    /// iOS says "You have changed the icon for “Cra”" after a change; it shows in the app or in SpringBoard.
    private func acknowledgeIconChange() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for host in [app!, springboard] {
            let alert = host.alerts.firstMatch
            if alert.waitForExistence(timeout: 3) {
                alert.buttons.firstMatch.tap()
                return
            }
        }
    }

    /// App Settings ▸ Change App Icon opens Arc Search's dock sheet with every icon on its shelf,
    /// the current one marked.
    func testChangeAppIconShowsTheDock() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let row = app.buttons["setting-app-icon"]
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
        scrollUntilHittable(row)
        row.tap()
        XCTAssertTrue(app.staticTexts["App Icon"].waitForExistence(timeout: 5))
        for icon in ["segments", "midnight", "mono", "violet"] {
            XCTAssertTrue(app.buttons["icon-\(icon)"].exists, icon)
        }
        XCTAssertTrue(app.buttons["icon-segments"].isSelected, "the current icon is marked")
        keep("icon-dock")
    }

    /// On iPad the dock's row of icons runs from the sheet's left margin and scrolls to its last icon, with no
    /// empty shelf either side. With Cra's four it sat in the middle under the title; Arc's set (24 Nov 2026)
    /// made the row wider than any iPad's sheet, so it scrolls as on the iPhone.
    func testIconDockRowFillsTheSheetOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the iPhone's row is covered by testChangeAppIconShowsTheDock")
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let row = app.buttons["setting-app-icon"]
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.staticTexts["App Icon"].waitForExistence(timeout: 5))
        sleep(1)
        let shelf = app.scrollViews.containing(.button, identifier: "icon-segments").firstMatch
        let first = app.buttons["icon-segments"].frame
        XCTAssertEqual(first.minX, shelf.frame.minX + 24, accuracy: 6, "the row starts at \(first.minX), not the sheet's left margin \(shelf.frame.minX + 24)")
        keep("icon-dock-ipad")
        let last = app.buttons["icon-landscape"]
        for _ in 0..<6 where !(last.exists && last.isHittable) { shelf.swipeLeft() }
        sleep(1)
        XCTAssertTrue(last.exists && last.isHittable, "the row never scrolled to Landscape")
        XCTAssertEqual(last.frame.maxX, shelf.frame.maxX - 24, accuracy: 6,
                       "the row ends at \(last.frame.maxX), not the sheet's right margin \(shelf.frame.maxX - 24)")
        keep("icon-dock-ipad-end")
    }
}

final class LanguagesTests: BrowserTestCase {
    /// App Settings ▸ Languages follows the iPhone until a language is picked, and keeps it.
    func testLanguagesKeepsTheChosenLanguage() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let menu = app.buttons["setting-languages"]
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
        scrollUntilHittable(menu)
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertEqual(menu.label, "Same as iPhone")
        menu.tap()
        let french = app.buttons["French"].firstMatch
        XCTAssertTrue(french.waitForExistence(timeout: 5))
        french.tap()
        expectation(for: NSPredicate(format: "label == 'French'"), evaluatedWith: menu)
        waitForExpectations(timeout: 5)
        app.buttons["Done"].tap()
        XCTAssertFalse(menu.waitForExistence(timeout: 1))
        sleep(1)
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
        scrollUntilHittable(app.buttons["setting-languages"])
        XCTAssertEqual(app.buttons["setting-languages"].label, "French")
    }
}

final class CustomSearchEngineTests: BrowserTestCase {
    /// Search Engine ▸ Custom asks for an address with %s; Go then searches there.
    func testACustomEngineTakesTheSearch() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let menu = app.buttons["setting-search-engine"]
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
        scrollUntilHittable(menu)
        menu.tap()
        app.buttons["Custom"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the address is asked for")
        // The field starts with "https://".
        field.tap()
        field.typeText("custom.invalid/find?q=%s")
        keep("custom-engine")
        app.alerts.buttons["Save"].tap()
        expectation(for: NSPredicate(format: "label == 'custom.invalid'"), evaluatedWith: menu)
        waitForExpectations(timeout: 5)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        app.buttons["tab-card-0"].tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText("pizza ovens\n")
        sleep(2)
        // The address never loads (.invalid); the new tab is named by its site.
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["tab-card-1"].label, "custom.invalid", "the search went to the custom engine")
    }
}

final class KagiSessionLinkTests: BrowserTestCase {
    // promise: #1284
    /// With Kagi as the engine, App Settings offers Kagi Session Link: a pasted private session link is kept (shown by
    /// its last four characters, through a relaunch) in a file of its own, never in settings.json, and Remove takes it
    /// off. Another engine shows no such row. CraCore's MobileKagiSessionLinkTests pins the address it searches with.
    func testAPastedSessionLinkIsKeptAndRemoved() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        openAppSettings()
        let menu = app.buttons["setting-search-engine"]
        scrollUntilHittable(menu)
        XCTAssertFalse(app.buttons["setting-kagi-link"].exists, "no session link with Google")
        menu.tap()
        app.buttons["Kagi"].firstMatch.tap()
        let row = app.buttons["setting-kagi-link"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Kagi offers its session link")
        scrollUntilHittable(row)
        row.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://kagi.com/search?token=AbCdEf123456&q=%s")
        keep("kagi-session-link")
        app.alerts.buttons["Save"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS '••••3456'"), evaluatedWith: row)
        waitForExpectations(timeout: 5)
        let saved = try String(contentsOf: data.appendingPathComponent(KagiSessionLink.fileName), encoding: .utf8)
        XCTAssertEqual(saved, "AbCdEf123456", "kept in its own file")
        let settings = try String(contentsOf: data.appendingPathComponent("settings.json"), encoding: .utf8)
        XCTAssertFalse(settings.contains("AbCdEf123456"), "never in settings.json")

        // Through a relaunch.
        app.terminate()
        app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        openAppSettings()
        let again = app.buttons["setting-kagi-link"]
        scrollUntilHittable(again)
        XCTAssertTrue(again.label.contains("••••3456"), again.label)
        again.tap()
        XCTAssertTrue(app.alerts.buttons["Remove"].waitForExistence(timeout: 5))
        app.alerts.buttons["Remove"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS 'Search signed in to Kagi'"), evaluatedWith: again)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.appendingPathComponent(KagiSessionLink.fileName).path))
    }

    private func openAppSettings() {
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 10))
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-default-browser"].waitForExistence(timeout: 5))
    }
}

final class LandscapeTests: BrowserTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// In landscape the search field stays on screen above the keyboard (fewer rows), and the
    /// page menu's address capsule stays below the top edge (the rest scrolls).
    func testSearchAndTheMenuFitInLandscape() {
        launch(["-CraOpenURL", "https://example.com/", "-CraSearch", "NO", "-CraFakeSuggestions", "YES"])
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("ovens")
        sleep(1)
        XCTAssertGreaterThanOrEqual(field.frame.minY, 0, "the field is on screen")
        XCTAssertTrue(field.isHittable)
        app.otherElements["search-dismiss"].firstMatch.tap()
        sleep(1)
        app.buttons["bar-menu"].tap()
        let host = app.staticTexts["menu-host"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertGreaterThanOrEqual(host.frame.minY, 0, "the address capsule is on screen")
        XCTAssertTrue(host.isHittable)
    }

    /// The page menu opened in landscape and turned upright stays open, its tiles in reach. It measured how open it
    /// was from where the bar's top had been in landscape, above the menu's new place upright, and took itself for
    /// closed: its tiles went and its address capsule became a plus out of place.
    func testThePageMenuStaysOpenWhenTurnedUpright() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        XCUIDevice.shared.orientation = .landscapeLeft
        // The bar lays out again for landscape: a tap before it has can miss the button (1 run in 3 under the suite).
        waitUntilHittable(app.buttons["bar-menu"])
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.staticTexts["menu-host"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        waitUntilHittable(app.buttons["menu-tile-share"])
        waitUntilHittable(app.buttons["menu-reload"])
        keep("page menu turned upright")
    }
}

final class FavoriteOrderTests: BrowserTestCase {
    /// A pinned site under the empty search field swiped left shows a red Remove, as iOS lists do; tapping it unpins
    /// the site, which leaves the list and the saved favorites.
    func testAFavoriteSwipedLeftCanBeUnpinned() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        let file = data.appendingPathComponent("favorites.json")
        let sites = (1...3).map { ["url": "https://fav\($0).invalid/", "title": "Fav \($0)"] }
        try JSONSerialization.data(withJSONObject: ["sites": sites]).write(to: file)
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        XCTAssertTrue(row(0).staticTexts["Fav 1"].waitForExistence(timeout: 5))
        let delete = app.buttons["favorite-delete"]
        XCTAssertFalse(delete.exists, "no Remove before the swipe")
        row(0).swipeLeft()
        XCTAssertTrue(delete.waitForExistence(timeout: 3) && delete.isHittable, "swiped left, the row shows Remove")
        XCTAssertEqual(delete.label, "Remove")
        XCTAssertTrue(app.staticTexts["Fav 1"].exists, "still listed until Remove is tapped")
        delete.tap()
        XCTAssertTrue(row(0).staticTexts["Fav 2"].waitForExistence(timeout: 3), "the next favorite moves up")
        XCTAssertFalse(app.staticTexts["Fav 1"].exists, "unpinned")
        XCTAssertFalse(delete.exists)
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(saved.contains("fav1.invalid"), "gone from the saved favorites")
        XCTAssertTrue(saved.contains("fav2.invalid"))
        // Closed and opened again, the drawer still leaves it out.
        app.otherElements["search-dismiss"].firstMatch.tap()
        waitUntilHittable(app.buttons["bar-search"])
        app.buttons["bar-search"].tap()
        XCTAssertTrue(row(0).staticTexts["Fav 2"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Fav 1"].exists)
    }

    /// A recent tab under the empty search field swiped left shows the same red Remove (#1407: Arc Search's links there
    /// could be swiped away); tapping it takes the row out of the list, the next one moves up, and it stays out when the
    /// drawer opens again. The Mac's tab stays pinned; only the list forgets it, in settings.json.
    // promise: #1407
    func testARecentTabSwipedLeftLeavesTheList() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        let sync = FileManager.default.temporaryDirectory.appendingPathComponent("cra-recent-\(UUID().uuidString)", isDirectory: true)
        for folder in [data, sync] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { for folder in [data, sync] { try? FileManager.default.removeItem(at: folder) } }
        // Inbox last used on the Mac on 17 Nov 2026, before the swipe: a tab used after it would come back.
        let sidebar = SpacesTests.macSidebar
        try Data(sidebar.utf8).write(to: sync.appendingPathComponent("sidebar.json"))
        // Searched before: the recent tabs, not the starter questions, fill the empty field's list.
        try Data(#"{"hasSearched":true}"#.utf8).write(to: data.appendingPathComponent("settings.json"))
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", sync.path]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        XCTAssertTrue(row(0).staticTexts["Inbox"].waitForExistence(timeout: 10))
        XCTAssertTrue(row(1).staticTexts["Docs"].exists)
        let delete = app.buttons["favorite-delete"]
        XCTAssertFalse(delete.exists, "no Remove before the swipe")
        row(0).swipeLeft()
        XCTAssertTrue(delete.waitForExistence(timeout: 3) && delete.isHittable, "swiped left, the recent tab shows Remove")
        XCTAssertEqual(delete.label, "Remove")
        delete.tap()
        XCTAssertTrue(row(0).staticTexts["Docs"].waitForExistence(timeout: 3), "the next recent tab moves up")
        XCTAssertFalse(app.scrollViews["suggestion-list"].staticTexts["Inbox"].exists, "swiped away")
        let saved = try String(contentsOf: data.appendingPathComponent("settings.json"), encoding: .utf8)
        XCTAssertTrue(saved.contains("dismissedRecentTabs"), "kept in settings.json")
        // Closed and opened again, the drawer still leaves it out.
        app.otherElements["search-dismiss"].firstMatch.tap()
        waitUntilHittable(app.buttons["bar-search"])
        app.buttons["bar-search"].tap()
        XCTAssertTrue(row(0).staticTexts["Docs"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.scrollViews["suggestion-list"].staticTexts["Inbox"].exists)
    }

    /// The phone's own closed tabs under the empty search field swipe away the same way (#1950: the reporter's rows
    /// were pages closed on the phone, where #1407's test swipes the Mac's): Remove takes the row out and the next
    /// closed tab moves up into its place.
    // promise: #1950
    func testAClosedPhoneTabSwipedLeftLeavesTheList() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        let now = Date()
        let open = MobileTab(url: Self.page("First"), title: "First", lastActive: now)
        let closed = [MobileTab(url: "https://haul.invalid/", title: "Your haul", lastActive: now.addingTimeInterval(-60)),
                      MobileTab(url: "https://econ.invalid/", title: "ECON", lastActive: now.addingTimeInterval(-120))]
        try JSONEncoder().encode(MobileTabsDocument(tabs: [open], selected: open.id, archived: closed))
            .write(to: data.appendingPathComponent("tabs.json"))
        try Data(#"{"hasSearched":true}"#.utf8).write(to: data.appendingPathComponent("settings.json"))
        app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        XCTAssertTrue(row(0).staticTexts["Your haul"].waitForExistence(timeout: 10), "the newest closed tab first")
        XCTAssertTrue(row(1).staticTexts["ECON"].exists)
        row(0).swipeLeft()
        let delete = app.buttons["favorite-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3) && delete.isHittable, "swiped left, the closed tab shows Remove")
        keep("closed tab swiped")
        delete.tap()
        XCTAssertTrue(row(0).staticTexts["ECON"].waitForExistence(timeout: 3), "the next closed tab moves up")
        XCTAssertFalse(app.scrollViews["suggestion-list"].staticTexts["Your haul"].exists, "swiped away")
    }

    /// A pinned site swiped open closes as another is dragged to a new place: its row takes the other site as the
    /// rows make room, and kept open it showed Remove on a site never swiped, a tap from unpinning it.
    func testAFavoriteSwipedOpenClosesWhenAnotherIsDragged() throws {
        let data = try favoritesDir(count: 3)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        XCTAssertTrue(row(2).staticTexts["Fav 3"].waitForExistence(timeout: 5))
        let delete = app.buttons["favorite-delete"]
        row(0).swipeLeft()
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "Fav 1 swiped open")
        row(2).press(forDuration: 0.8, thenDragTo: row(0), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(row(0).staticTexts["Fav 3"].waitForExistence(timeout: 3), "Fav 3 dragged to the top")
        XCTAssertTrue(delete.waitForNonExistence(timeout: 3), "no Remove left open on the row Fav 3 moved into")
    }

    /// A pinned site swiped open while another is open takes Remove over from it: the other closes as this one opens,
    /// and a swipe let go short leaves the other open.
    func testSwipingAnotherFavoriteOpenClosesTheFirst() throws {
        let data = try favoritesDir(count: 3)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        XCTAssertTrue(row(1).staticTexts["Fav 2"].waitForExistence(timeout: 5))
        let delete = app.buttons["favorite-delete"]
        row(0).swipeLeft()
        waitUntilHittable(delete)
        XCTAssertEqual(delete.frame.midY, row(0).frame.midY, accuracy: 1, "Remove on Fav 1")
        // Let go a quarter of the way: Fav 2 springs back and Fav 1 opens again.
        let start = row(1).coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -22, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
        waitUntilHittable(delete)
        XCTAssertEqual(app.buttons.matching(identifier: "favorite-delete").count, 1)
        XCTAssertEqual(delete.frame.midY, row(0).frame.midY, accuracy: 1, "still on Fav 1")
        row(1).swipeLeft()
        waitUntilHittable(delete)
        XCTAssertEqual(app.buttons.matching(identifier: "favorite-delete").count, 1, "Fav 1 closed")
        XCTAssertEqual(delete.frame.midY, row(1).frame.midY, accuracy: 1, "Remove on Fav 2")
    }

    /// A data folder whose favorites are `count` sites, Fav 1 to Fav `count`.
    private func favoritesDir(count: Int) throws -> URL {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let sites = (1...count).map { ["url": "https://fav\($0).invalid/", "title": "Fav \($0)"] }
        try JSONSerialization.data(withJSONObject: ["sites": sites]).write(to: data.appendingPathComponent("favorites.json"))
        return data
    }

    /// Every pinned site shows under the empty search field, not only the four in view: the list scrolls to the
    /// rest, past the row views the sheet starts with too.
    func testEveryFavoriteShowsUnderTheEmptyField() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        let sites = (1...12).map { ["url": "https://fav\($0).invalid/", "title": "Fav \($0)"] }
        try JSONSerialization.data(withJSONObject: ["sites": sites]).write(to: data.appendingPathComponent("favorites.json"))
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        XCTAssertTrue(row(0).staticTexts["Fav 1"].waitForExistence(timeout: 5))
        let list = app.scrollViews["suggestion-list"]
        // Rows out of view aren't in the tree: scrolling brings up the fifth, then the twelfth.
        XCTAssertFalse(app.staticTexts["Fav 5"].exists)
        list.swipeUp()
        XCTAssertTrue(app.staticTexts["Fav 5"].waitForExistence(timeout: 3), "the fifth favorite is listed")
        for _ in 0..<4 where !(app.staticTexts["Fav 12"].exists && app.staticTexts["Fav 12"].isHittable) { list.swipeUp() }
        XCTAssertTrue(app.staticTexts["Fav 12"].exists && app.staticTexts["Fav 12"].isHittable, "and the twelfth")
    }

    /// A favorite under the empty search field can be held and dragged to another place, and
    /// keeps it.
    func testAFavoriteCanBeDraggedToAnotherPlace() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Starred</title><h1>Heading</h1>",
                "-CraSearch", "NO", "-CraFakeShare", "https://saved.invalid/page", "-CraFakeShareTo", "favorites"])
        waitForPage("Heading")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.buttons["menu-tile-pin"].waitForExistence(timeout: 5))
        app.buttons["menu-tile-pin"].tap()
        XCTAssertEqual(app.buttons["menu-tile-pin"].label, "Pinned")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        app.buttons["bar-search"].tap()
        let shared = app.staticTexts["Shared page"], starred = app.staticTexts["Starred"]
        XCTAssertTrue(starred.waitForExistence(timeout: 5) && shared.exists)
        XCTAssertLessThan(shared.frame.minY, starred.frame.minY, "the shared link came first")
        starred.press(forDuration: 0.8, thenDragTo: shared, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertLessThan(starred.frame.minY, shared.frame.minY, "dragged above")
        app.otherElements["search-dismiss"].firstMatch.tap()
        sleep(1)
        app.buttons["bar-search"].tap()
        XCTAssertTrue(starred.waitForExistence(timeout: 5))
        XCTAssertLessThan(starred.frame.minY, shared.frame.minY, "the new order is kept")
    }
}

final class AppleIntelligenceTests: BrowserTestCase {
    /// An iPhone that can run Apple Intelligence shows Browse for Me even with it switched off;
    /// a tap asks to switch it on instead of browsing (Victor, 13 Nov).
    func testWithAppleIntelligenceOffBrowseForMeAsksToTurnItOn() {
        launch(["-CraAIState", "off"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        let chip = app.buttons["browse-for-me"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the button shows")
        chip.tap()
        let alert = app.alerts["Turn on Apple Intelligence"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Open Settings"].exists)
        keep("apple-intelligence-off")
        alert.buttons["Not Now"].tap()
        XCTAssertFalse(alert.waitForExistence(timeout: 1))
        XCTAssertFalse(app.staticTexts["browse-query"].exists, "nothing was browsed")
    }

    /// A phone that can't run Apple Intelligence has no Browse for Me at all.
    func testAPhoneWithoutAppleIntelligenceHasNoBrowseForMe() {
        launch(["-CraAIState", "unsupported"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("pizza ovens")
        XCTAssertTrue(app.staticTexts["pizza ovens"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["browse-for-me"].exists)
    }
}

final class RecentTabsTests: BrowserTestCase {
    // promise: #1325
    func testAClosedTabOnAnotherPortShowsUnderTheEmptyField() throws {
        let firstPort = try XCTUnwrap(URL(string: fixtureBase)?.port)
        let secondPort = try XCTUnwrap(URL(string: secondFixtureBase)?.port)
        launch(["-CraOpenURL", fixtureBase + "/port", "-CraSearch", "NO"])
        waitForPage("Port \(firstPort)")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(secondFixtureBase + "/port\n")
        waitForPage("Port \(secondPort)")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        waitForStillFrame(app.buttons["tab-card-1"])
        app.buttons["tab-card-1"].swipeUp(velocity: .fast)
        XCTAssertFalse(app.buttons["tab-card-1"].waitForExistence(timeout: 2))
        app.buttons["tab-card-0"].tap()
        waitForPage("Port \(firstPort)")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["suggestion-0"].staticTexts["Port \(secondPort)"].waitForExistence(timeout: 10),
                      "a closed tab on another port is another page")
        keep("recent-tabs-other-port")
    }

    /// Under the empty search field: the Mac's pinned tabs, then the phone's recently closed tabs, never its open
    /// ones, which the tab switcher has (Arc Search as jefvel found it, PR #910). A Mac row opens a new tab; a
    /// closed one comes back from the archive instead of opening a copy.
    // promise: #591
    func testRecentTabsShowUnderTheEmptyField() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-recent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sidebar = SpacesTests.macSidebar.replacingOccurrences(of: "2026-11-17T10:00:00Z", with: "2099-11-17T10:00:00Z")
        try Data(sidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        app.textFields["search-field"].typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        // Second goes to the archive; First stays open.
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        app.buttons["tab-card-1"].swipeUp(velocity: .fast)
        XCTAssertFalse(app.buttons["tab-card-1"].waitForExistence(timeout: 2))
        app.buttons["tab-card-0"].tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let row = { (n: Int) in self.app.descendants(matching: .any)["suggestion-\(n)"] }
        // The Mac's pinned tabs, Inbox used last, then Docs (in a folder), never used; then the closed Second.
        XCTAssertTrue(row(0).staticTexts["Inbox"].waitForExistence(timeout: 10))
        XCTAssertTrue(row(1).staticTexts["Docs"].exists)
        XCTAssertTrue(row(2).staticTexts["Second"].waitForExistence(timeout: 5))
        let list = app.scrollViews["suggestion-list"]
        XCTAssertFalse(list.staticTexts["First"].exists, "an open tab is in the tab switcher, not here")
        XCTAssertFalse(list.staticTexts["Story"].exists, "a Mac Today tab isn't a pinned tab")
        keep("recent-tabs")
        row(2).tap()
        waitForPage("Second")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5), "Second came back from the archive")
        XCTAssertFalse(app.buttons["tab-card-2"].exists, "as itself, not as a copy")
        app.buttons["tab-card-1"].tap()
        waitForPage("Second")
        app.buttons["bar-search"].tap()
        XCTAssertTrue(row(0).staticTexts["Inbox"].waitForExistence(timeout: 10))
        row(0).tap()
        waitForPage("Inbox")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-2"].waitForExistence(timeout: 5), "a Mac tab opens as a new tab")
    }

    /// A page open in a private tab doesn't take the same page's closed tab out of the list under the empty field: a
    /// private tab is a world apart, as the archive, which keeps none, already has it.
    // promise: #1213
    func testAPrivateTabDoesNotHideTheSamePagesClosedTab() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        field.typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        // Second goes to the archive.
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-1"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-1"])
        app.buttons["tab-card-1"].swipeUp(velocity: .fast)
        XCTAssertFalse(app.buttons["tab-card-1"].waitForExistence(timeout: 2))
        app.buttons["tab-card-0"].tap()
        waitForPage("First")
        // The same page again, in a private tab.
        app.buttons["bar-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        XCTAssertTrue(app.staticTexts["incognito-band"].waitForExistence(timeout: 3))
        // Back on the normal tab, the empty field still offers the closed Second.
        app.buttons["bar-tabs"].tap()
        let first = app.buttons.matching(NSPredicate(format: "label == 'First'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        waitForStillFrame(first)
        first.tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        waitForValue("Off", of: app.buttons["search-incognito"])
        let row = app.descendants(matching: .any)["suggestion-0"]
        XCTAssertTrue(row.staticTexts["Second"].waitForExistence(timeout: 10), "the closed tab, though a private tab has its page")
        keep("recent-tabs-private")
    }
}

/// Block Cookie Banners and a page its consent banner locks (#1466).
final class CookieBannerScrollTests: BrowserTestCase {
    // promise: #1466
    /// The Guardian's consent banner (Sourcepoint) keeps the page from scrolling while it shows. Block Cookie Banners
    /// hid the banner and left the lock, so only the first screen of the article could be read. The page scrolls now.
    func testAPageLockedByItsHiddenConsentBannerStillScrolls() {
        launch(["-CraOpenURL", fixtureBase + "/consent-locked", "-CraSearch", "NO"])
        waitForPage("Consent Locked")
        let heading = app.webViews.staticTexts["Consent Locked"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.staticTexts["Consent Banner: we use cookies"].exists, "the banner is hidden")
        for _ in 0..<4 { app.webViews.firstMatch.swipeUp() }
        sleep(2)
        keep("consent-locked page after scrolling")
        XCTAssertFalse(heading.isHittable, "scrolled past the heading")
    }
}

/// The page menu's type as Arc Search's (#1744): the address 14 pt medium and the rows 16 pt medium (they were 18 pt
/// regular, bigger and lighter than Arc's), and the tile labels in Arc's grey. `-CraMenuTypeReadout YES` reads the
/// fonts and colour off the drawn labels into the hidden `menu-type` element.
final class MenuTypeTests: BrowserTestCase {
    // promise: #1744
    func testTheMenusTypeIsArcSearchs() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraMenuTypeReadout", "YES"])
        waitForPage("First")
        app.buttons["bar-menu"].tap()
        let type = app.descendants(matching: .any)["menu-type"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        XCTAssertEqual(type.value as? String, "host 14 medium; row 16 medium; tile 11 medium grey")
    }
}

/// The synced Spaces' rows as Arc Search's (#1744): the reporter thought them bigger and heavier, then found an Arc Search
/// screenshot of them, and measured they are the same. The readout says what the rows are drawn with.
final class SyncedRowTypeTests: BrowserTestCase {
    // promise: #1744
    func testTheSyncedRowsTypeIsArcSearchs() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo", "-CraSyncedRowTypeReadout", "YES"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        if noThanks.waitForExistence(timeout: 8) { noThanks.tap() }
        let type = app.descendants(matching: .any)["synced-row-type"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        XCTAssertEqual(type.value as? String, "title 18 regular; icon 21 at x 29; title at x 61; rows 56 apart")
    }
}
