import Testing
@testable import CraCore

@Suite struct CommandBarPlacementTests {
    /// Arc 1.178.1 in windows 520, 684 and 900 pt tall: the bar's top 91.5, 173.5 and 281.5 pt below the window's top,
    /// whether it lists recent tabs or a query's suggestions. Cra 1.0.2 put it at 138 in the 684 pt window.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2006"), arguments: [(520.0, 91.5), (684.0, 173.5), (900.0, 281.5)])
    func theTopIsWhereArcsIs(height: Double, belowTop: Double) {
        let minY = 200.0
        let top = CommandBarPlacement.top(windowMinY: minY, windowHeight: height)
        #expect(minY + height - top == belowTop)
    }

    /// The same distance above the middle in any window, so a taller window moves the bar half as far down.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2006"))
    func itFollowsTheMiddle() {
        let small = CommandBarPlacement.top(windowMinY: 0, windowHeight: 600)
        let tall = CommandBarPlacement.top(windowMinY: 0, windowHeight: 1000)
        #expect(small == 468.5)
        #expect(tall == 668.5)
    }
}
