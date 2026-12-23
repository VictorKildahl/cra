import CoreGraphics
import Testing
@testable import CraCore

@Suite struct CommandBarPlacementTests {
    /// Arc 1.178.1 in windows 520, 684 and 900 pt tall: the bar's top 91.5, 173.5 and 281.5 pt below the window's top,
    /// whether it lists recent tabs or a query's suggestions. Cra 1.0.2 put it at 138 in the 684 pt window.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2006"), arguments: [(520.0, 91.5), (684.0, 173.5), (900.0, 281.5)])
    func theTopIsWhereArcsIs(height: Double, belowTop: Double) {
        let minY = 200.0
        let top = CommandBarPlacement.top(windowMinY: minY, windowHeight: height)
        #expect(minY + height - top == belowTop)
    }

    /// The same distance above the middle in any window, so a taller window moves the bar half as far down.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2006"))
    func itFollowsTheMiddle() {
        let small = CommandBarPlacement.top(windowMinY: 0, windowHeight: 600)
        let tall = CommandBarPlacement.top(windowMinY: 0, windowHeight: 1000)
        #expect(small == 468.5)
        #expect(tall == 668.5)
    }

    /// Arc in giladgd's picture (#2320), a 1204 pt window with a split: over the left pane the bar is on the
    /// pane's middle, over the right one its right edge is 80 pt inside the window's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func inASplitTheAddressBarIsOverItsPane() {
        let window = CGRect(x: 100, y: 50, width: 1204, height: 840)
        let left = CGRect(x: 328, y: 140, width: 477, height: 741), right = CGRect(x: 815, y: 140, width: 477, height: 741)
        let overLeft = CommandBarPlacement.topLeft(pane: left, window: window, width: 766, height: 328.5)
        #expect(overLeft.x + 383 == left.midX)
        #expect(overLeft.y == left.midY + 168.5)
        #expect(CommandBarPlacement.topLeft(pane: right, window: window, width: 766, height: 328.5).x + 766 == window.maxX - 80)
    }

    /// Over a stacked split's panes the bar and its longest list stay inside the window.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func overAStackedPaneTheWholeListStaysInTheWindow() {
        let window = CGRect(x: 0, y: 0, width: 1200, height: 700)
        let upper = CGRect(x: 240, y: 355, width: 950, height: 335), lower = CGRect(x: 240, y: 10, width: 950, height: 335)
        #expect(CommandBarPlacement.topLeft(pane: upper, window: window, width: 766, height: 328.5).y == 620)
        #expect(CommandBarPlacement.topLeft(pane: lower, window: window, width: 766, height: 328.5).y == 408.5)
    }

    /// A window with no room for the margins keeps the bar where a single tab's is.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aSmallWindowKeepsTheBarInItsMiddle() {
        let window = CGRect(x: 0, y: 0, width: 700, height: 450)
        let place = CommandBarPlacement.topLeft(pane: CGRect(x: 350, y: 10, width: 340, height: 430), window: window, width: 620, height: 328.5)
        #expect(place == CGPoint(x: 40, y: 393.5))
    }
}
