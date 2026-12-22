import CoreGraphics
import CraCore
import Testing

struct SpacePagerWindowTests {
    @Test func restWindowMatchesThreeSpaceMinimumAndKeepsNeighborsVisible() {
        #expect(SpacePagerWindow.materializedRange(count: 1, index: 0, origin: 0) == 0...0)
        #expect(SpacePagerWindow.materializedRange(count: 2, index: 0, origin: 0) == 0...1)
        #expect(SpacePagerWindow.materializedRange(count: 3, index: 0, origin: 0) == 0...2)
        #expect(SpacePagerWindow.materializedRange(count: 5, index: 0, origin: 0) == 0...2)
        #expect(SpacePagerWindow.materializedRange(count: 5, index: 1, origin: 1) == 0...2)
        #expect(SpacePagerWindow.materializedRange(count: 5, index: 2, origin: 2) == 1...3)
        #expect(SpacePagerWindow.materializedRange(count: 5, index: 4, origin: 4) == 2...4)

        #expect(SpacePagerWindow.visiblePages(count: 0, index: 0, origin: 0, moving: false) == 0...0)
        #expect(SpacePagerWindow.visiblePages(count: 1, index: 0, origin: 0, moving: false) == 0...0)
        #expect(SpacePagerWindow.visiblePages(count: 2, index: 0, origin: 0, moving: false) == 0...1)
        #expect(SpacePagerWindow.visiblePages(count: 8, index: 0, origin: 0, moving: false) == 0...1)
        #expect(SpacePagerWindow.visiblePages(count: 8, index: 2, origin: 2, moving: false) == 1...3)
        #expect(SpacePagerWindow.visiblePages(count: 8, index: 7, origin: 7, moving: false) == 6...7)
        #expect(SpacePagerWindow.visiblePages(count: 8, index: 2, origin: 5, moving: false) == 1...3)

        #expect(SpacePagerWindow.glassPages(index: 0, origin: 0) == -1...1)
        #expect(SpacePagerWindow.crossedRange(count: 0, fromPage: 0, toIndex: 0) == nil)
    }

    @Test func farJumpCoversEveryIntermediateColumn() {
        #expect(SpacePagerWindow.materializedRange(count: 5, index: 3, origin: 0) == 0...4)
        #expect(SpacePagerWindow.visiblePages(count: 5, index: 3, origin: 0, moving: true) == 0...4)
        #expect(SpacePagerWindow.crossedRange(count: 5, fromPage: 0, toIndex: 3) == 0...3)

        #expect(SpacePagerWindow.materializedRange(count: 5, index: 4, origin: 0) == 0...4)
        #expect(SpacePagerWindow.visiblePages(count: 5, index: 4, origin: 0, moving: true) == 0...4)
        #expect(SpacePagerWindow.crossedRange(count: 5, fromPage: 0, toIndex: 4) == 0...4)

        #expect(SpacePagerWindow.materializedRange(count: 5, index: 0, origin: 4) == 0...4)
        #expect(SpacePagerWindow.visiblePages(count: 5, index: 0, origin: 4, moving: true) == 0...4)
        #expect(SpacePagerWindow.crossedRange(count: 5, fromPage: 4, toIndex: 0) == 0...4)

        #expect(SpacePagerWindow.materializedRange(count: 7, index: 6, origin: 0) == 0...6)
        #expect(SpacePagerWindow.visiblePages(count: 7, index: 6, origin: 0, moving: true) == 0...6)

        #expect(SpacePagerWindow.visiblePages(count: 8, index: 0, origin: 3.6, moving: true) == 0...4)
        #expect(SpacePagerWindow.visiblePages(count: 8, index: 5, origin: 1.2, moving: true) == 1...6)
    }

    @Test func fastSwipeAndOvershootCoverVisibleColumns() {
        let count = 5
        let targets: [CGFloat] = [0.25, 0.8, 1.5, 2.3, 3.1, 3.7, 4.0, 3.6, 1.2, 4.3, -0.3]
        for target in targets {
            let needed = SpacePagerWindow.materializedRange(count: count, index: 0, origin: target)
            let visible = SpacePagerWindow.visiblePages(count: count, index: 0, origin: target, moving: true)
            let crossed = SpacePagerWindow.crossedRange(count: count, fromPage: target, toIndex: 0)!
            for i in crossed {
                #expect(needed.contains(i), "swipe target \(target) mounts column \(i)")
                #expect(visible.contains(i), "swipe target \(target) marks column \(i) visible")
            }
        }

        #expect(SpacePagerWindow.materializedRange(count: 5, index: 4, origin: 4.4) == 2...4)
        #expect(SpacePagerWindow.visiblePages(count: 5, index: 4, origin: 4.4, moving: true) == 3...4)
        #expect(SpacePagerWindow.visiblePages(count: 5, index: 0, origin: -0.4, moving: true) == 0...1)
        #expect(SpacePagerWindow.crossedRange(count: 5, fromPage: 4.4, toIndex: 4) == 4...4)
        #expect(SpacePagerWindow.crossedRange(count: 5, fromPage: -0.4, toIndex: 0) == 0...0)
    }

    /// A space moved to another place among the spaces slides along the strip at the same size.
    @Test(.bug("https://github.com/crabrowser/cra/pull/2409"))
    func aColumnThatOnlyMovesCatchesUpWithoutALayout() {
        let old = CGRect(x: 0, y: 0, width: 240, height: 600)
        let moved = old.offsetBy(dx: 240, dy: 0), wider = CGRect(x: 0, y: 0, width: 260, height: 600)
        #expect(!SpacePagerWindow.laysOut(fresh: false, visible: true, from: old, to: moved))
        #expect(!SpacePagerWindow.laysOut(fresh: false, visible: true, from: old, to: old))
        #expect(SpacePagerWindow.laysOut(fresh: false, visible: true, from: old, to: wider))
        #expect(!SpacePagerWindow.laysOut(fresh: false, visible: false, from: old, to: wider), "a hidden one waits until it shows")
        #expect(SpacePagerWindow.laysOut(fresh: true, visible: false, from: old, to: old))
        #expect(!SpacePagerWindow.laysOut(fresh: true, visible: true, from: .zero, to: .zero), "no room yet")
    }
}
