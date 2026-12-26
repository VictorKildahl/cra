import CoreGraphics
import CraCore
import Testing

/// The updater window opens centred over the browser window in use, not wherever NSWindow.center() put it.
struct DialogPlacementTests {
    // A Studio Display at 3200 × 1800 with the menu bar (visible frame 25 pt shorter).
    let visible = CGRect(x: 0, y: 0, width: 3200, height: 1775)
    let updater = CGSize(width: 270, height: 342)

    @Test func itIsCentredOverTheBrowserWindow() {
        let browser = CGRect(x: 218, y: 92, width: 2880, height: 1628)
        let f = DialogPlacement.centre(updater, over: browser, within: visible)
        #expect(f.midX == browser.midX)
        #expect(f.midY == browser.midY)
        #expect(f.size == updater)
    }

    @Test func aBrowserWindowNearTheEdgeKeepsTheUpdaterOnScreen() {
        // Mostly off the left and bottom edges: centred over it, the updater would hang off the display.
        let browser = CGRect(x: -500, y: -300, width: 800, height: 600)
        let f = DialogPlacement.centre(updater, over: browser, within: visible)
        #expect(f.minX == visible.minX)
        #expect(f.minY == visible.minY)
    }

    @Test func aWindowTallerThanTheDisplayIsShrunkToFit() {
        let small = CGRect(x: 0, y: 0, width: 1280, height: 300)
        let f = DialogPlacement.centre(updater, over: small, within: small)
        #expect(f.height == 300)
        #expect(f.minY == 0)
    }

    @Test func onAnotherDisplayItStaysOnThatDisplay() {
        // The browser window on a display to the right of the main one.
        let right = CGRect(x: 3200, y: 0, width: 2560, height: 1440)
        let browser = CGRect(x: 3400, y: 200, width: 1600, height: 1000)
        let f = DialogPlacement.centre(updater, over: browser, within: right)
        #expect(right.contains(f))
        #expect(f.midX == browser.midX)
    }
}
