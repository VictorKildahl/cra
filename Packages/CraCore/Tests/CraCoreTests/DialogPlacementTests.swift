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

    // MARK: The middle it keeps

    private let wide = CGSize(width: 692, height: 342)
    private func middle(_ origin: CGPoint?, _ size: CGSize) throws -> CGPoint {
        let at = try #require(origin)
        return CGPoint(x: at.x + size.width / 2, y: at.y + size.height / 2)
    }

    @Test func growingAndShrinkingKeepTheMiddle() throws {
        var kept = KeptMiddle()
        kept.opened(at: CGRect(origin: CGPoint(x: 1000, y: 700), size: updater))
        #expect(try middle(kept.resized(to: wide, within: visible), wide) == CGPoint(x: 1135, y: 871))
        #expect(try middle(kept.resized(to: updater, within: visible), updater) == CGPoint(x: 1135, y: 871))
    }

    @Test func aDragMovesTheMiddleAlsoBeforeTheFirstNewSize() throws {
        var kept = KeptMiddle()
        kept.opened(at: CGRect(origin: CGPoint(x: 1000, y: 700), size: updater))
        kept.moved(to: CGRect(origin: CGPoint(x: 1060, y: 740), size: updater))
        #expect(try middle(kept.resized(to: wide, within: visible), wide) == CGPoint(x: 1195, y: 911))
    }

    @Test func aMoveThatComesWithANewSizeIsNoDrag() throws {
        var kept = KeptMiddle()
        kept.opened(at: CGRect(origin: CGPoint(x: 1000, y: 700), size: updater))
        kept.moved(to: CGRect(origin: CGPoint(x: 1000, y: 500), size: wide))
        #expect(kept.middle == CGPoint(x: 1135, y: 871))
    }

    @Test func atTheEdgeItStaysOnScreenAndGoesBackToItsMiddle() throws {
        var kept = KeptMiddle()
        kept.opened(at: CGRect(origin: CGPoint(x: 10, y: 700), size: updater))
        #expect(kept.resized(to: wide, within: visible)?.x == visible.minX)
        #expect(try middle(kept.resized(to: updater, within: visible), updater) == CGPoint(x: 145, y: 871))
    }

    @Test func beforeItOpenedThereIsNothingToKeep() {
        var kept = KeptMiddle()
        kept.moved(to: CGRect(origin: .zero, size: .zero))
        #expect(kept.middle == nil)
        #expect(kept.resized(to: wide, within: visible) == nil)
    }

    @Test func openingItAgainForgetsTheDrag() {
        var kept = KeptMiddle()
        kept.opened(at: CGRect(origin: CGPoint(x: 1000, y: 700), size: updater))
        kept.moved(to: CGRect(origin: CGPoint(x: 1060, y: 740), size: updater))
        kept.opened(at: CGRect(origin: CGPoint(x: 1000, y: 700), size: updater))
        #expect(kept.middle == CGPoint(x: 1135, y: 871))
    }
}
