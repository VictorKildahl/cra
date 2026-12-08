import CoreGraphics
import CraCore
import Foundation
import Testing

/// Swapping a split's panes (pane menu and a pane dragged by its toolbar) and the divider's 50/50 snap (#1417).
struct SplitPaneSwapTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func twoPanesTradePlacesAndThePlacesKeepTheirWidths() throws {
        var data = SplitData()
        data.widthFactors = [a: 0.7, b: 0.3]
        let (order, out) = try #require(SplitPaneSwap.swapped(data, children: [a, b], a, b))
        #expect(order == [b, a])
        // The left place stays 70 %: b is in it now.
        #expect(out.widthFactors == [b: 0.7, a: 0.3])
        #expect(out.orientation == data.orientation)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func swapIsItsOwnUndo() throws {
        var data = SplitData()
        data.widthFactors = [a: 0.2, b: 0.5, c: 0.3]
        let once = try #require(SplitPaneSwap.swapped(data, children: [a, b, c], a, c))
        #expect(once.children == [c, b, a])
        let twice = try #require(SplitPaneSwap.swapped(once.data, children: once.children, a, c))
        #expect(twice.children == [a, b, c])
        #expect(twice.data == data)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func stackedPanesTradeLinesAndShares() throws {
        var data = SplitData()
        data.stacks = SplitStacks(lines: [[a], [b, c]], lineFactors: [0.6, 0.4], paneFactors: [b: 0.25, c: 0.75])
        let (order, out) = try #require(SplitPaneSwap.swapped(data, children: [a, b, c], a, c))
        #expect(order == [c, b, a])
        #expect(out.stacks?.lines == [[c], [b, a]])
        #expect(out.stacks?.lineFactors == [0.6, 0.4])
        // The lower place of the second line keeps 75 %: a is in it now.
        #expect(out.stacks?.paneFactors == [b: 0.25, a: 0.75])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func aGridKeepsItsSizes() throws {
        var data = SplitData()
        data.grid = SplitGridFactors(columns: [0.6, 0.4], rows: [0.5, 0.5])
        let out = try #require(SplitPaneSwap.swapped(data, children: [a, b, c, d], b, d))
        #expect(out.children == [a, d, c, b])
        #expect(out.data.grid == data.grid)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func nothingToSwapWithoutTwoPanesOfTheSplit() {
        #expect(SplitPaneSwap.swapped(SplitData(), children: [a, b], a, a) == nil)
        #expect(SplitPaneSwap.swapped(SplitData(), children: [a, b], a, c) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func theMenuOffersSwapForTwoAndSwapWithForMore() {
        #expect(SplitPaneSwap.menuEntry(pane: a, children: [a, b]) == .swap(with: b))
        #expect(SplitPaneSwap.menuEntry(pane: b, children: [a, b]) == .swap(with: a))
        #expect(SplitPaneSwap.menuEntry(pane: b, children: [a, b, c]) == .swapWith([a, c]))
        #expect(SplitPaneSwap.menuEntry(pane: a, children: [a]) == nil)
        #expect(SplitPaneSwap.menuEntry(pane: d, children: [a, b]) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func aDraggedPaneDropsOnTheOtherPaneUnderThePointer() {
        let frames: [UUID: CGRect] = [a: CGRect(x: 0, y: 0, width: 400, height: 600),
                                      b: CGRect(x: 410, y: 0, width: 400, height: 600)]
        #expect(SplitPaneSwap.dropTarget(at: CGPoint(x: 600, y: 300), dragged: a, frames: frames) == b)
        #expect(SplitPaneSwap.dropTarget(at: CGPoint(x: 200, y: 300), dragged: a, frames: frames) == nil, "over its own pane")
        #expect(SplitPaneSwap.dropTarget(at: CGPoint(x: 405, y: 300), dragged: a, frames: frames) == nil, "over the gap")
        #expect(SplitPaneSwap.dropTarget(at: CGPoint(x: 900, y: 300), dragged: a, frames: frames) == nil, "outside")
    }

    // MARK: Snap

    func twoPanes(width: CGFloat = 1000) -> SplitPaneLayout {
        SplitPaneLayout(panes: [.init(id: a, factor: 0.3), .init(id: b, factor: 0.7)], orientation: .horizontal,
                        containerSize: CGSize(width: width, height: 800))
    }

    /// 990 pt to share: equal is 495 each, and the left pane starts at 297.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func theDividerSnapsEqualWithinTwelvePoints() {
        let layout = twoPanes()
        let near = layout.dragging(dividerAfter: 0, by: 495 - 297 - 11)
        #expect(near.snapped)
        #expect(near.factors[a] == 0.5 && near.factors[b] == 0.5)
        let far = layout.dragging(dividerAfter: 0, by: 495 - 297 - 13)
        #expect(!far.snapped)
        #expect(SplitPaneLayout.Constants.snapDistance == 12)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func stackAndGridDragsSayWhenTheySnap() {
        let stacks = SplitStackLayout(ids: [a, b], stacks: SplitStacks(lines: [[a], [b]], lineFactors: [0.3, 0.7]),
                                      orientation: .horizontal, containerSize: CGSize(width: 1000, height: 800))
        let divider = stacks.compute().dividers[0]
        #expect(stacks.draggingSnap(divider, by: 190).snapped)
        #expect(!stacks.draggingSnap(divider, by: 100).snapped)
        #expect(stacks.dragging(divider, by: 190) == stacks.draggingSnap(divider, by: 190).stacks)
    }

    /// What a drag that sees `steps` ticks at each step.
    func ticks(startsSnapped: Bool, _ steps: [Bool]) -> [Bool] {
        var tick = SplitSnapTick(startsSnapped: startsSnapped)
        return steps.map { tick.offer(snapped: $0) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func theSnapTicksOnceAsItSnaps() {
        // Snaps, stays snapped, leaves, snaps again.
        #expect(ticks(startsSnapped: false, [false, true, true, false, true]) == [false, true, false, false, true])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func aDragFromEqualPanesTicksOnlyAfterLeavingTheSnap() {
        #expect(ticks(startsSnapped: true, [true, false, true]) == [false, false, true])
    }
}
