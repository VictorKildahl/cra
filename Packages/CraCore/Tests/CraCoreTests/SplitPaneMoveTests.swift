import CoreGraphics
import CraCore
import Foundation
import Testing

/// Where a split's pane dragged by its bar lands, and the split that makes.
struct SplitPaneMoveTests {
    let a = UUID(), b = UUID(), c = UUID()
    let area = CGRect(x: 0, y: 0, width: 1200, height: 800)

    /// `ids` side by side in even thirds or halves, a drag beginning on `pane`'s bar (its top edge).
    func row(_ ids: [UUID], pane: UUID, data: SplitData = SplitData(), stacking: Bool = true, grid: Bool = false) throws -> SplitPaneMove {
        let w = area.width / CGFloat(ids.count)
        let frames = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, CGRect(x: CGFloat($0) * w, y: 0, width: w, height: 800)) })
        return try #require(SplitPaneMove(pane: pane, children: ids, data: data, frames: frames, area: area, stacking: stacking, grid: grid,
                                          start: CGPoint(x: frames[pane]!.midX, y: 790)))
    }

    /// a over c on the left, b on the right.
    func stacked(pane: UUID) throws -> (move: SplitPaneMove, data: SplitData) {
        var data = SplitData()
        data.stacks = SplitStacks(lines: [[a, c], [b]], lineFactors: [0.5, 0.5])
        let frames = [a: CGRect(x: 0, y: 400, width: 600, height: 400), c: CGRect(x: 0, y: 0, width: 600, height: 400),
                      b: CGRect(x: 600, y: 0, width: 600, height: 800)]
        let move = try #require(SplitPaneMove(pane: pane, children: [a, c, b], data: data, frames: frames, area: area, stacking: true, grid: false,
                                              start: CGPoint(x: frames[pane]!.midX, y: frames[pane]!.maxY - 10)))
        return (move, data)
    }

    func go(_ move: inout SplitPaneMove, _ x: CGFloat, _ y: CGFloat) -> SplitPaneMove.Target {
        _ = move.move(to: CGPoint(x: x, y: y))
        return move.target
    }

    /// The middle of the other pane is its place; over its own pane or outside the panes, the dragged one goes back.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1417"))
    func aDraggedPaneDropsOnTheOtherPaneUnderThePointer() throws {
        var move = try row([a, b], pane: a)
        #expect(go(&move, 900, 400) == .place(b))
        #expect(go(&move, 300, 400) == .home, "over its own pane")
        #expect(go(&move, 900, 400) == .place(b))
        #expect(go(&move, 900, 1200) == .home, "outside")
        #expect(move.result(from: SplitData()) == nil)
    }

    @Test func theMiddleOfAPaneTakesItsPlaceAndThePlacesKeepTheirSizes() throws {
        var data = SplitData()
        data.widthFactors = [a: 0.5, b: 0.3, c: 0.2]
        var move = try row([a, b, c], pane: a, data: data)
        #expect(go(&move, 1000, 400) == .place(c))
        let out = try #require(move.result(from: data))
        #expect(out.children == [b, c, a])
        #expect(out.data.widthFactors == [b: 0.5, c: 0.3, a: 0.2])
        #expect(go(&move, 200, 400) == .home)
        #expect(move.result(from: data) == nil)
    }

    @Test func aDragAlongTheBarsRearrangesAndNeverStacks() throws {
        var three = try row([a, b, c], pane: a)
        for x in stride(from: 200.0, through: 1190, by: 30) { _ = go(&three, x, 790) }
        #expect(three.target == .place(c))
        var two = try row([a, b], pane: a)
        #expect(go(&two, 900, 795) == .place(b))
    }

    @Test func theTopCountsOnceTheDragHasBeenAwayFromIt() throws {
        var move = try row([a, b, c], pane: a)
        #expect(go(&move, 600, 400) == .place(b))
        #expect(go(&move, 600, 790) == .stack(b, after: false))
        let out = try #require(move.result(from: SplitData()))
        #expect(out.data.stacks?.lines == [[a, b], [c]])
        #expect(out.children == [a, b, c])
    }

    @Test func backWhereItWasPickedUpIsHomeEvenAfterGoingAway() throws {
        var two = try row([a, b], pane: a)
        #expect(go(&two, 900, 400) == .place(b))
        #expect(go(&two, 310, 785) == .home)
        // The other pane's top still turns the split.
        #expect(go(&two, 900, 785) == .flip(first: true))
        #expect(go(&two, 310, 785) == .home)
        // Picked up near its left edge, a stacked pane goes back there rather than to a column of its own.
        var (_, data) = try stacked(pane: c)
        data.orientation = .horizontal
        let frames = [a: CGRect(x: 0, y: 400, width: 600, height: 400), c: CGRect(x: 0, y: 0, width: 600, height: 400),
                      b: CGRect(x: 600, y: 0, width: 600, height: 800)]
        var move = try #require(SplitPaneMove(pane: c, children: [a, c, b], data: data, frames: frames, area: area, stacking: true, grid: false,
                                              start: CGPoint(x: 24, y: 390)))
        #expect(go(&move, 900, 400) == .place(b))
        #expect(go(&move, 24, 380) == .home)
        #expect(go(&move, 590, 200) == .line(c, after: true))
    }

    @Test func theBottomOfAPaneStacksUnderIt() throws {
        var move = try row([a, b, c], pane: a)
        #expect(go(&move, 1000, 60) == .stack(c, after: true))
        let out = try #require(move.result(from: SplitData()))
        #expect(out.data.stacks?.lines == [[b], [c, a]])
        #expect(out.children == [b, c, a])
    }

    @Test func aPlaceOnceOfferedIsKeptALittleFurtherIn() throws {
        var move = try row([a, b, c], pane: a)
        // 30 % up from the bottom: not near enough to be found, near enough to be kept.
        #expect(go(&move, 1000, 240) == .place(c))
        #expect(go(&move, 1000, 100) == .stack(c, after: true))
        #expect(go(&move, 1000, 240) == .stack(c, after: true))
        #expect(go(&move, 1000, 400) == .place(c))
    }

    @Test func withoutStackingThreePanesOnlyChangePlaces() throws {
        var move = try row([a, b, c], pane: a, stacking: false)
        #expect(go(&move, 1000, 60) == .place(c))
        var grid = try row([a, b, c], pane: a, grid: true)
        #expect(go(&grid, 1000, 60) == .place(c))
        // A grid's panes trade; the ones between stay.
        #expect(grid.result(from: SplitData())?.children == [c, b, a])
    }

    @Test func twoPanesTurnTheOtherWayAtTheTopAndBottom() throws {
        for stacking in [true, false] {
            var data = SplitData()
            data.widthFactors = [a: 0.8, b: 0.2]
            var move = try row([a, b], pane: a, data: data, stacking: stacking)
            #expect(go(&move, 300, 60) == .flip(first: false))
            let under = try #require(move.result(from: data))
            #expect(under.children == [b, a])
            #expect(under.data.orientation == .vertical)
            #expect(under.data.widthFactors.isEmpty)
            #expect(go(&move, 300, 400) == .home)
            #expect(go(&move, 900, 780) == .flip(first: true))
            #expect(move.result(from: data)?.children == [a, b])
        }
    }

    @Test func twoPanesOneOverTheOtherGoSideBySideAtTheSides() throws {
        var data = SplitData()
        data.orientation = .vertical
        let frames = [a: CGRect(x: 0, y: 400, width: 1200, height: 400), b: CGRect(x: 0, y: 0, width: 1200, height: 400)]
        var move = try #require(SplitPaneMove(pane: b, children: [a, b], data: data, frames: frames, area: area, stacking: true, grid: false,
                                              start: CGPoint(x: 600, y: 390)))
        #expect(go(&move, 1150, 300) == .flip(first: false))
        let out = try #require(move.result(from: data))
        #expect(out.children == [a, b])
        #expect(out.data.orientation == .horizontal)
    }

    @Test func twoPanesLeftInOneStackAreAPlainSplit() throws {
        // The third pane was closed: one line of two, over each other in a split whose lines are columns.
        var data = SplitData()
        data.stacks = SplitStacks(lines: [[a, b]])
        let frames = [a: CGRect(x: 0, y: 400, width: 1200, height: 400), b: CGRect(x: 0, y: 0, width: 1200, height: 400)]
        var move = try #require(SplitPaneMove(pane: a, children: [a, b], data: data, frames: frames, area: area, stacking: true, grid: false,
                                              start: CGPoint(x: 600, y: 790)))
        #expect(go(&move, 1150, 600) == .flip(first: false))
        let out = try #require(move.result(from: data))
        #expect(out.children == [b, a] && out.data.orientation == .horizontal && out.data.stacks == nil)
        #expect(go(&move, 600, 200) == .place(b))
        #expect(move.result(from: data)?.data.stacks?.lines == [[b, a]])
    }

    @Test func aStackedPaneGetsALineOfItsOwnAtASide() throws {
        var (move, data) = try stacked(pane: c)
        // At the right edge of its own column, and at the far right of the split.
        #expect(go(&move, 570, 200) == .line(c, after: true))
        var out = try #require(move.result(from: data))
        #expect(out.children == [a, c, b])
        // Every pane alone in its line: a plain row again, sharing evenly.
        #expect(out.data.stacks == nil)
        #expect(out.data.widthFactors.values.allSatisfy { abs($0 - 1.0 / 3) < 0.001 })
        #expect(go(&move, 1190, 400) == .line(b, after: true))
        out = try #require(move.result(from: data))
        #expect(out.children == [a, b, c])
    }

    @Test func stackedPanesTradePlacesAcrossLines() throws {
        var (move, data) = try stacked(pane: b)
        #expect(go(&move, 300, 200) == .place(c))
        #expect(move.result(from: data)?.data.stacks?.lines == [[a, b], [c]])
        // Under c, leaving the right column empty: one column of three, the lines' last.
        #expect(go(&move, 300, 20) == .stack(c, after: true))
        #expect(move.result(from: data)?.data.stacks?.lines == [[a, c, b]])
    }

    @Test func landingWhereItAlreadyIsChangesNothing() throws {
        var (move, data) = try stacked(pane: c)
        // Under a, where c is: its share stays as it was dragged to.
        #expect(go(&move, 300, 420) == .stack(a, after: true))
        #expect(move.result(from: data) == nil)
    }

    /// The empty place says where the pane goes, in a dragged tab's words (Victor, 22 Dec 2026).
    @Test func theEmptyPlaceSaysWhereThePaneGoes() throws {
        let plain = SplitData()
        var two = try row([a, b], pane: a)
        #expect(two.label(from: plain) == nil, "picked up, nothing to say yet")
        #expect(go(&two, 900, 400) == .place(b))
        #expect(two.label(from: plain) == "Add Right Split")
        _ = go(&two, 300, 60)
        #expect(two.label(from: plain) == "Add Bottom Split")
        _ = go(&two, 900, 780)
        #expect(two.label(from: plain) == "Add Top Split")
        #expect(go(&two, 300, 400) == .home)
        #expect(two.label(from: plain) == nil, "back home")

        var three = try row([a, b, c], pane: c)
        _ = go(&three, 600, 400)
        #expect(three.label(from: plain) == "Add Split Here")
        _ = go(&three, 200, 400)
        #expect(three.label(from: plain) == "Add Left Split")
        _ = go(&three, 200, 20)
        #expect(three.label(from: plain) == "Add Bottom Split")
    }

    @Test func theEmptyPlaceSaysWhereAStackedPaneGoes() throws {
        var (move, data) = try stacked(pane: b)
        #expect(go(&move, 300, 200) == .place(c))
        #expect(move.label(from: data) == "Add Bottom Split", "c's place under a")
        (move, data) = try stacked(pane: c)
        #expect(go(&move, 570, 200) == .line(c, after: true))
        #expect(move.label(from: data) == "Add Split Here", "between the two columns")
        #expect(go(&move, 1190, 400) == .line(b, after: true))
        #expect(move.label(from: data) == "Add Right Split")
        #expect(go(&move, 300, 420) == .stack(a, after: true))
        #expect(move.label(from: data) == nil, "where it already is")
        var grid = try row([a, b, c], pane: a, stacking: false, grid: true)
        #expect(go(&grid, 1000, 400) == .place(c))
        #expect(grid.label(from: SplitData()) == "Add Split Here")
    }

    @Test func outsideThePanesItGoesBack() throws {
        var move = try row([a, b], pane: a)
        #expect(go(&move, 900, 400) == .place(b))
        #expect(go(&move, 900, 815) == .flip(first: true))
        #expect(go(&move, 900, 830) == .home)
        #expect(go(&move, -60, 400) == .home)
    }

    @Test func onlyAPaneOfASplitMoves() {
        let frames = [a: area]
        #expect(SplitPaneMove(pane: a, children: [a], data: SplitData(), frames: frames, area: area, stacking: true, grid: false, start: .zero) == nil)
        #expect(SplitPaneMove(pane: c, children: [a, b], data: SplitData(), frames: frames, area: area, stacking: true, grid: false, start: .zero) == nil)
    }
}
