import CraCore
import Foundation
import Testing

/// A dragged tab offers a split only after resting on another tab's middle, as in Arc (#942).
struct SidebarSplitHoldTests {
    /// Each step: the row under the pointer's middle (nil: elsewhere) at a time; what the hold says.
    static func run(_ steps: [(UUID?, TimeInterval)]) -> [Bool] {
        var hold = SidebarSplitHold()
        return steps.map { hold.over($0.0, at: $0.1) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func splitWaitsForTheHold() {
        let a = UUID()
        let held = Self.run([(a, 0), (a, SidebarSplitHold.delay / 2), (a, SidebarSplitHold.delay), (a, 2)])
        #expect(held == [false, false, true, true])
    }

    /// Moving across rows only reorders: each new row, and leaving the middle, starts the wait over.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func anotherRowStartsOver() {
        let a = UUID(), b = UUID()
        let held = Self.run([(a, 0), (b, 0.9), (a, 1.8), (nil, 2.5), (a, 2.6), (a, 3.6)])
        #expect(held == [false, false, false, false, false, true])
        var hold = SidebarSplitHold()
        _ = hold.over(a, at: 2.6)
        let left = hold.remaining(at: 2.6 + SidebarSplitHold.delay / 2) ?? 0
        #expect(abs(left - SidebarSplitHold.delay / 2) < 1e-9)
        _ = hold.over(nil, at: 4)
        let none = hold.remaining(at: 4)
        #expect(none == nil)
    }

    /// Arc shows the split about 0.22 s after the dragged tab reaches a tab's middle (#1125's recording,
    /// 13 frames at 60 fps); Cra waited 1 s. A brief touch on the middle still reorders (#942).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1125"))
    func splitShowsAsSoonAsArcs() {
        let a = UUID()
        let held = Self.run([(a, 10), (a, 10.1), (a, 10.25)])
        #expect(held == [false, false, true])
    }
}

/// The dragged row keeps its size, as Arc's does (#942).
struct SidebarDragImageTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func draggedRowKeepsItsSize() {
        #expect(SidebarDragImage.scale == 1)
        // NSDraggingItem.ImageComponentKey.icon is the one AppKit shrinks.
        #expect(SidebarDragImage.componentKey != "icon")
    }
}
