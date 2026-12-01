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
        let held = Self.run([(a, 10), (a, 10.5), (a, 10 + SidebarSplitHold.delay), (a, 12)])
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
        let left = hold.remaining(at: 3) ?? 0
        #expect(abs(left - 0.6) < 1e-9)
        _ = hold.over(nil, at: 4)
        let none = hold.remaining(at: 4)
        #expect(none == nil)
    }

    /// Arc's wait is 1–2 s by the reporter's account; Cra takes the short end.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func delayIsOneSecond() {
        #expect(SidebarSplitHold.delay == 1)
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
