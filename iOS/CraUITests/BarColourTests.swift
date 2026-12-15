import XCTest

/// The bar's light or dark where no status band shows: an iPhone on its side, the iPhone Duo.
final class BarColourTests: BrowserTestCase {
    private static let text = "<h1 style=color:white;font-family:-apple-system>Dark</h1>"
    /// Dark to look at, but its theme-color is white.
    private static let darkUnderWhiteThemeColor = "data:text/html,<meta name=viewport content=width=device-width>"
        + "<meta name=theme-color content=white><body style=background:rgb(33,37,41);margin:0;height:3000px>\(text)"
    /// Dark to look at, but its own background is white, under a dark box the size of the page.
    private static let darkBoxOnWhite = "data:text/html,<meta name=viewport content=width=device-width>"
        + "<body style=margin:0><div style=background:rgb(33,37,41);min-height:3000px>\(text)</div>"

    /// The bar's slab between the tab button and the pill, as the screen shows it.
    private func slabColour() -> (r: Int, g: Int, b: Int) {
        let window = app.windows.firstMatch
        let tabs = app.buttons["bar-tabs"].frame, pill = app.buttons["bar-search"].frame
        // On the Duo's rail (#1682) the pill stands below the tab button: the slab between them is the gap above the pill.
        let stacked = pill.minY > tabs.maxY
        let point = stacked
            ? CGPoint(x: tabs.midX - window.frame.minX, y: (tabs.maxY + pill.minY) / 2 - window.frame.minY)
            : CGPoint(x: (tabs.maxX + pill.minX) / 2 - window.frame.minX, y: tabs.midY - window.frame.minY)
        // A sideways screen's screenshot keeps its pixels upright and only says how to turn them:
        // drawn again, they come the way the screen shows them.
        let taken = window.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = taken.scale
        let shot = UIGraphicsImageRenderer(size: taken.size, format: format).image { _ in taken.draw(at: .zero) }
        guard let cg = shot.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let scale = CGFloat(cg.width) / window.frame.width
        let column = min(cg.width - 1, max(0, Int(point.x * scale)))
        let row = min(cg.height - 1, max(0, Int(point.y * scale)))
        let i = row * cg.bytesPerRow + column * (cg.bitsPerPixel / 8)
        let first = Int(bytes[i]), third = Int(bytes[i + 2])
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        return (bgra ? third : first, Int(bytes[i + 1]), bgra ? first : third)
    }

    /// Dark to look at and declares nothing else: its bar was always right.
    private static let plainDark = "data:text/html,<meta name=viewport content=width=device-width>"
        + "<body style=background:rgb(33,37,41);margin:0;height:3000px>\(text)"

    /// The bar's slab over `page`, titled `title`, on a screen with no status band, after `then`.
    /// Nil where there is none here.
    private func slab(over page: String, title: String = "Dark", arguments: [String] = [],
                      then: (() -> Void)? = nil) -> (r: Int, g: Int, b: Int)? {
        launch(["-CraOpenURL", page, "-CraSearch", "NO"] + arguments)
        waitForPage(title)
        // The closed Duo has no band as it is; an iPhone goes on its side for none.
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        defer {
            XCUIDevice.shared.orientation = .portrait
            app.terminate()
        }
        let window = app.windows.firstMatch.frame
        let duo = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"
        guard window.width > window.height || duo else { return nil }
        then?()
        keep("bar over a dark page")
        return slabColour()
    }

    // promise: #1231
    /// Where no band shows, the bar takes the page it sits on: a page dark to look at gives the
    /// same bar as a plain dark page, whatever colour it declares for its top. It took the
    /// declared colour, which only the band shows, so on the closed iPhone Duo and an iPhone on
    /// its side a dark site that declares white had a near-white bar (234 of 255 against 111),
    /// and on the Duo a black clock on the dark page.
    func testWithNoStatusBandTheBarTakesThePageUnderIt() throws {
        guard let dark = slab(over: Self.plainDark) else {
            return XCTFail("The screen didn't turn, and this isn't the iPhone Duo")
        }
        let shade = { (c: (r: Int, g: Int, b: Int)) in (c.r + c.g + c.b) / 3 }
        XCTAssertLessThan(shade(dark), 170, "a plain dark page's bar is dark: \(dark)")
        for page in [Self.darkUnderWhiteThemeColor, Self.darkBoxOnWhite] {
            guard let c = slab(over: page) else { continue }
            XCTAssertLessThanOrEqual(abs(shade(c) - shade(dark)), 12, "the plain dark page's bar \(dark), not a light one: \(c) on \(page)")
        }
    }

    // promise: #1231
    /// Reader stands over the page in its own colours: dark in a dark app, whatever the page is.
    /// Where no band shows, the bar took the page's colour under Reader, so over a light article
    /// in a dark app it was light under Reader's dark page. It takes Reader's while Reader is up.
    func testWithNoStatusBandTheBarTakesReadersColour() throws {
        let dark = ["-CraAppearance", "dark"]
        guard let reference = slab(over: Self.plainDark, arguments: dark) else {
            return XCTFail("The screen didn't turn, and this isn't the iPhone Duo")
        }
        let reader = slab(over: ReadingTests.article, title: "About Pizza", arguments: dark) {
            self.app.buttons["bar-menu"].tap()
            self.app.buttons["menu-row-displayOptions"].tap()
            XCTAssertTrue(self.app.buttons["menu-row-readerMode"].waitForExistence(timeout: 3))
            self.app.buttons["menu-row-readerMode"].tap()
            XCTAssertTrue(self.app.webViews["reader"].waitForExistence(timeout: 10))
        }
        guard let reader else { return }
        let shade = { (c: (r: Int, g: Int, b: Int)) in (c.r + c.g + c.b) / 3 }
        XCTAssertLessThanOrEqual(abs(shade(reader) - shade(reference)), 12,
                                 "the bar over dark Reader matches a dark page's \(reference), not the light page under it: \(reader)")
    }
}
