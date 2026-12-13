import XCTest

/// The page's view runs on under the bar while WebKit lays its content out clear of it (iOS 26's
/// obscured content insets): the bar's material has the page behind it, and a sticky bottom edge
/// sits on the bar's top rather than under it.
final class PageUnderBarTests: BrowserTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) else {
            throw XCTSkip("a page runs under the bar only with iOS 26's obscured content insets")
        }
        if ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" {
            throw XCTSkip("XCTest screen capture is blank on this display (iPhone Duo inner screen); the pixel check cannot judge Cra here")
        }
    }

    private func luminance(_ c: (r: Int, g: Int, b: Int)) -> Double {
        (0.2126 * Double(c.r) + 0.7152 * Double(c.g) + 0.0722 * Double(c.b)) / 255
    }

    /// The bar's top edge, from the pill's frame (the controls' centre is 31.5 pt below the bar's
    /// top and the pill is 39 pt tall) or, with the bar closed, from the strip that brings it back.
    private var barTop: CGFloat {
        let pill = app.buttons["bar-search"]
        if pill.exists { return pill.frame.minY - 12 }
        return app.buttons["bar-reveal"].frame.minY
    }

    /// A page titled `title` with a sticky footer button of its own.
    private static func stickyPage(_ title: String) -> String {
        "data:text/html,<meta/name=viewport/content=width=device-width><title>\(title)</title>"
            + "<body/style=margin:0><h1>\(title)</h1><div/style=height:3000px></div>"
            + "<button/style=display:block;width:100vw;height:44px;font-size:20px;position:sticky;bottom:0>Footer</button>"
    }

    /// The web view reaches the screen's bottom edge, under the bar and past the home indicator,
    /// not just the bar's top or the safe area's edge: the bar's material has the page behind it
    /// all the way down, while a sticky bottom still sits on the bar's top
    /// (`testAStickyFooterSitsOnTheBarsTop`).
    func testThePagesViewRunsUnderTheBar() {
        launch(["-CraOpenURL", Self.stickyPage("Under"), "-CraSearch", "NO"])
        waitForPage("Under")
        let web = app.webViews.firstMatch
        XCTAssertGreaterThan(web.frame.maxY, barTop + 30,
                             "the page runs under the bar: \(web.frame) vs bar top \(barTop)")
        XCTAssertEqual(web.frame.maxY, app.windows.firstMatch.frame.maxY, accuracy: 0.5,
                       "the page runs on to the screen's edge: \(web.frame)")
        keep("page under the bar")
    }

    /// A sticky bottom: 0 sits on the bar's top on a page laid out above it, not under the bar.
    func testAStickyFooterSitsOnTheBarsTop() {
        launch(["-CraOpenURL", Self.stickyPage("Sticky"), "-CraSearch", "NO"])
        waitForPage("Sticky")
        let footer = app.webViews.buttons["Footer"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.frame.maxY, barTop, accuracy: 4,
                       "the sticky footer sits on the bar's top: \(footer.frame) vs \(barTop)")
        keep("sticky footer")
    }

    /// An app sized to the screen with `100vh` keeps its bottom strip above the bar, not under it,
    /// as Excel for the web's sheet tabs were: WebKit measures `vh` from the view's frame, so a
    /// page the bar never leaves ends at the bar's top.
    func testAScreenSizedAppKeepsItsBottomStripAboveTheBar() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>Sheets</title>"
                + "<body/style=margin:0;height:100vh;display:flex;flex-direction:column;overflow:hidden>"
                + "<div/style=flex:1><h1>Sheets</h1></div>"
                + "<button/style=flex:none;height:44px;font-size:20px>Sheet1</button>", "-CraSearch", "NO"])
        waitForPage("Sheets")
        let tab = app.webViews.buttons["Sheet1"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertEqual(tab.frame.maxY, barTop, accuracy: 4, "the sheet tab sits on the bar's top: \(tab.frame) vs \(barTop)")
        XCTAssertTrue(tab.isHittable, "the sheet tab can be tapped")
        XCTAssertEqual(app.webViews.firstMatch.frame.maxY, barTop, accuracy: 2,
                       "the page the bar never leaves ends at its top: \(app.webViews.firstMatch.frame)")
        keep("screen-sized app above the bar")
    }

    /// The page's visible bottom stays on the bar's top on every frame of the bar's travel, both
    /// under a dragging finger and through the settle after it: a sticky `bottom: 0` rides the
    /// bar rather than jump to it at the end. The trace keeps how often the page's covered bottom
    /// moved, the most it was ever apart from the bar's top, and the range WebKit was given.
    func testThePagesBottomStaysOnTheBarAsItMoves() {
        launch(["-CraOpenURL", Self.stickyPage("Travel"), "-CraSearch", "NO", "-CraTraceViewport", "YES"])
        waitForPage("Travel")
        let trace = app.descendants(matching: .any)["viewport-trace"]
        XCTAssertTrue(trace.waitForExistence(timeout: 5))
        /// "changes N apart N range N" as the app wrote it.
        func traced() -> [Int] { (trace.value as? String ?? "").split(separator: " ").compactMap { Int($0) } }
        let web = app.webViews.firstMatch

        let before = traced()
        XCTAssertEqual(before.count, 3)
        dragThePage(web, by: -300)
        sleep(1)
        XCTAssertTrue(app.buttons["bar-reveal"].waitForExistence(timeout: 3), "the slow drag up put the bar away")
        let away = traced()
        XCTAssertEqual(away.count, 3)
        guard before.count == 3, away.count == 3 else { return }
        XCTAssertGreaterThan(away[0] - before[0], 5, "the page's bottom followed the bar frame by frame (\(trace.value ?? "nil"))")
        XCTAssertLessThanOrEqual(away[1], 1, "the page's bottom never left the bar's top (\(trace.value ?? "nil"))")
        XCTAssertGreaterThan(away[2], 30, "WebKit knows the bar's whole range")

        dragThePage(web, by: 250)
        sleep(1)
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 3), "the slow drag down brought the bar back")
        let back = traced()
        XCTAssertEqual(back.count, 3)
        guard back.count == 3 else { return }
        XCTAssertGreaterThan(back[0] - away[0], 5, "on the way back too (\(trace.value ?? "nil"))")
        XCTAssertLessThanOrEqual(back[1], 1, "the page's bottom never left the bar's top (\(trace.value ?? "nil"))")
        let footer = app.webViews.buttons["Footer"]
        XCTAssertEqual(footer.frame.maxY, barTop, accuracy: 4, "the sticky footer is on the bar's top")
        keep("page bottom on the bar")
    }

    /// The page's last line can still be brought above the bar: the covered area under it is
    /// scroll room, not content that is lost.
    func testTheLastOfAPageScrollsClearOfTheBar() {
        launch(["-CraOpenURL", "data:text/html,<meta/name=viewport/content=width=device-width><title>End</title>"
                + "<body/style=margin:0><h1>End</h1><div/style=height:3000px></div><h2>Last line</h2>", "-CraSearch", "NO"])
        waitForPage("End")
        let web = app.webViews.firstMatch
        let last = app.webViews.staticTexts["Last line"]
        for _ in 0..<6 where !last.isHittable { web.swipeUp() }
        sleep(1)
        XCTAssertTrue(last.isHittable, "the last line can be reached: \(last.frame)")
        XCTAssertLessThanOrEqual(last.frame.maxY, barTop + 2, "the last line stays clear of the bar")
        keep("last line clear")
    }

    /// The bar's material takes the page's colour behind it: red through the glass over a red
    /// page, blue over a blue one.
    func testTheBarsMaterialTakesThePagesColour() {
        launch(["-CraOpenURL", Self.colouredPage("Red", "red"), "-CraSearch", "NO"])
        waitForPage("Red")
        sleep(1)
        let red = screenColour(x: 0.25, y: 0.94)
        XCTAssertGreaterThan(red.r, red.b + 15, "the bar over a red page is red: \(red)")
        keep("red through the glass")

        launch(["-CraOpenURL", Self.colouredPage("Blue", "blue"), "-CraSearch", "NO"])
        waitForPage("Blue")
        sleep(1)
        let blue = screenColour(x: 0.25, y: 0.94)
        XCTAssertGreaterThan(blue.b, blue.r + 15, "the bar over a blue page is blue: \(blue)")
        keep("blue through the glass")
    }

    /// The bar takes the colour under it, not the page's top: over a white page bottom with a
    /// black top band, the bar is light while the status band keeps the black.
    func testTheBarTakesTheColourBelowItNotThePagesTop() {
        launch(["-CraOpenURL", fixtureBase + "/two-tones", "-CraSearch", "NO", "-CraAppearance", "light"])
        waitForPage("Two Tones")
        sleep(1)
        let bar = screenColour(x: 0.25, y: 0.94)
        XCTAssertGreaterThan(luminance(bar), 0.6, "the bar is light over the white page below it: \(bar)")
        let band = screenColour(x: 0.08, y: 0.006)
        XCTAssertLessThan(luminance(band), 0.1, "the status band keeps the page's black top: \(band)")
        keep("bottom colour, not top")
    }

    /// On a light page the bar takes a thick light material (`MobileBottomBar.material`): in dark
    /// mode, over a light grey page, it reads nearly white rather than the dark material's grey.
    /// Over a dark page it keeps the thin one and stays dark. Colours by name: a launch address keeps
    /// `%23` as typed.
    func testALightPagesBarIsLiftedWhite() {
        launch(["-CraOpenURL", Self.colouredPage("Light", "silver"), "-CraSearch", "NO", "-CraAppearance", "dark"])
        waitForPage("Light")
        sleep(1)
        let light = screenColour(x: 0.25, y: 0.94)
        XCTAssertGreaterThan(luminance(light), 0.82, "the light page's bar is lifted white: \(light)")
        keep("white lift over a light page")

        launch(["-CraOpenURL", Self.colouredPage("Dark", "black"), "-CraSearch", "NO", "-CraAppearance", "dark"])
        waitForPage("Dark")
        sleep(1)
        let dark = screenColour(x: 0.25, y: 0.94)
        XCTAssertLessThan(luminance(dark), 0.35, "the dark page's bar has no white lift: \(dark)")
    }

    /// An incognito tab's bar lays near-black over its material (`Palette.incognitoBar`), so
    /// it reads black even over a white page in a light app.
    func testAnIncognitoTabsBarIsBlack() {
        openIncognitoTab()
        let bar = screenColour(x: 0.25, y: 0.94)
        XCTAssertLessThan(luminance(bar), 0.1, "the incognito tab's bar is black over a white page: \(bar)")
        keep("incognito bar over a white page")
    }

    /// Over the tab row the bar has no slab, incognito or not: an incognito tab's black goes with
    /// the bar's material and leaves the row's buttons floating on the backdrop.
    func testAnIncognitoTabsBarFloatsOverTheTabRow() {
        openIncognitoTab()
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
        settle(app.buttons["tab-card-0"])
        let bar = screenColour(x: 0.25, y: 0.94)
        XCTAssertGreaterThan(luminance(bar), 0.6, "no black slab under the tab row's buttons: \(bar)")
        keep("incognito tab row")
    }

    // promise: #1620
    func testAnIncognitoTabsRowButtonsKeepTheRowsInk() throws {
        try checkIncognitoTabRowInk(appearance: "light", brightest: false)
    }

    func testAnIncognitoTabsRowButtonsKeepTheRowsWhiteInkInDarkMode() throws {
        try checkIncognitoTabRowInk(appearance: "dark", brightest: true)
    }

    private func checkIncognitoTabRowInk(appearance: String, brightest: Bool) throws {
        openIncognitoTab(appearance: appearance)
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        settle(card)

        let shot = XCUIScreen.main.screenshot().image
        let image = try XCTUnwrap(shot.cgImage)
        // XCTest frames are in points. The screenshot records the whole screen in pixels.
        let scale = CGFloat(image.width) / app.windows.firstMatch.frame.width
        continueAfterFailure = true
        for id in ["bar-spaces", "bar-search", "bar-settings"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.exists, "missing \(id)")
            let frame = button.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
            let colour = try ink(in: frame, of: image, brightest: brightest)
            if brightest {
                XCTAssertGreaterThan(luminance(colour), 0.8, "\(id) brightest pixel: \(colour)")
            } else {
                XCTAssertLessThan(luminance(colour), 0.5, "\(id) darkest pixel: \(colour)")
            }
        }
        keep("incognito tab row buttons")
    }

    private func ink(in frame: CGRect, of image: CGImage, brightest: Bool) throws -> (r: Int, g: Int, b: Int) {
        let bounds = frame.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try XCTUnwrap(image.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let bgra = image.bitmapInfo.contains(.byteOrder32Little)
        var extreme: (r: Int, g: Int, b: Int)?
        if !bounds.isEmpty {
            for row in Int(bounds.minY)..<Int(bounds.maxY) {
                for column in Int(bounds.minX)..<Int(bounds.maxX) {
                    let i = row * image.bytesPerRow + column * (image.bitsPerPixel / 8)
                    let first = Int(bytes[i]), third = Int(bytes[i + 2])
                    let colour = (r: bgra ? third : first, g: Int(bytes[i + 1]), b: bgra ? first : third)
                    if let current = extreme {
                        let value = luminance(colour)
                        let previous = luminance(current)
                        if brightest ? value > previous : value < previous { extreme = colour }
                    } else {
                        extreme = colour
                    }
                }
            }
        }
        return try XCTUnwrap(extreme, "no pixels inside \(frame)")
    }

    /// An incognito page's taller band moves its top down, not its bottom: its sticky bottom sits on
    /// the bar's top, as on any page, rather than 22 points lower, behind the bar.
    func testAnIncognitoPagesStickyFooterSitsOnTheBarsTop() {
        openIncognitoTab(Self.stickyPage("Secret"))
        let footer = app.webViews.buttons["Footer"]
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        XCTAssertEqual(footer.frame.maxY, barTop, accuracy: 4,
                       "the private page's sticky footer sits on the bar's top: \(footer.frame) vs \(barTop)")
        keep("incognito sticky footer")
    }

    /// A white page, then an incognito tab with `page`, another white one unless given.
    private func openIncognitoTab(_ page: String = colouredPage("Secret", "white"), appearance: String = "light") {
        launch(["-CraOpenURL", Self.colouredPage("First", "white"), "-CraSearch", "NO", "-CraAppearance", appearance])
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText(page + "\n")
        waitForPage("Secret")
        sleep(1)
    }

    private static func colouredPage(_ title: String, _ colour: String) -> String {
        "data:text/html,<meta/name=viewport/content=width=device-width><title>\(title)</title>"
            + "<body/style=margin:0;background:\(colour);height:100vh><h1>\(title)</h1>"
    }
}
