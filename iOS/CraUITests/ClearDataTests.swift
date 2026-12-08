import XCTest

/// App Settings ▸ Clear Browsing Data…'s sheet, as the screen shows it.
final class ClearDataTests: BrowserTestCase {
    /// The screen's colour at `point` (in the window's points).
    private func colour(at point: CGPoint) -> (r: Int, g: Int, b: Int) {
        let window = app.windows.firstMatch
        let shot = window.screenshot().image
        guard let cg = shot.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let scale = CGFloat(cg.width) / window.frame.width
        let column = min(cg.width - 1, max(0, Int((point.x - window.frame.minX) * scale)))
        let row = min(cg.height - 1, max(0, Int((point.y - window.frame.minY) * scale)))
        let i = row * cg.bytesPerRow + column * (cg.bitsPerPixel / 8)
        let first = Int(bytes[i]), third = Int(bytes[i + 2])
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        return (bgra ? third : first, Int(bytes[i + 1]), bgra ? first : third)
    }

    private func isGreen(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.g > 120 && c.g > c.r + 50 && c.g > c.b + 50 }

    // promise: #1340
    /// In dark mode the sheet's on switches are green and the Clear button is a green capsule under its white label, as
    /// the settings list's switches are. The sheet took App Settings' text colour (`.tint(.primary)`, white in dark mode):
    /// an on switch was a white pill with no knob to see, and Clear was white text on a white capsule.
    func testTheClearDataSheetIsReadableInDarkMode() {
        // The issue's way in: the tab switcher's gear, then Clear Browsing Data….
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraAppearance", "dark"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        app.buttons["bar-settings"].tap()
        XCTAssertTrue(app.buttons["setting-global-site-settings"].waitForExistence(timeout: 5))
        let row = app.buttons["setting-clear-data"]
        scrollUntilHittable(row)
        row.tap()
        let siteData = app.switches["clear-site-data"]
        XCTAssertTrue(siteData.waitForExistence(timeout: 5))
        sleep(1)
        keep("clear-data-sheet-dark")
        XCTAssertEqual(siteData.value as? String, "1")

        // The switch sits at the row's trailing end: some of its track is green.
        let frame = siteData.frame
        let track = stride(from: frame.maxX - 90, to: frame.maxX - 10, by: 4).map { colour(at: CGPoint(x: $0, y: frame.midY)) }
        XCTAssertTrue(track.contains(where: isGreen), "an on switch is green: \(track)")

        // The Clear button's capsule, left of its label, is green and not the white of the text on it.
        let clear = app.buttons["clear-confirm"].frame
        let fill = colour(at: CGPoint(x: clear.minX + 16, y: clear.midY))
        XCTAssertTrue(isGreen(fill), "the Clear button is green under its white label: \(fill)")
    }
}
