import CoreGraphics
@testable import CraCore
import Foundation
import Testing

/// ⌃⌘ and an arrow move the focus to the pane on that side of the focused one.
struct SplitPaneFocusTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    func frames(_ lines: [[UUID]], _ orientation: SplitOrientation = .horizontal) -> [UUID: CGRect] {
        SplitStackLayout(ids: lines.flatMap { $0 }, stacks: SplitStacks(lines: lines), orientation: orientation,
                         containerSize: CGSize(width: 1200, height: 800)).compute().frames
    }

    /// A row: one pane at a time, and nothing past its ends or across it.
    @Test func alongARow() {
        let f = frames([[a], [b], [c]])
        #expect(SplitPaneFocus.neighbor(of: a, .right, frames: f) == b, "the next pane, not the last")
        #expect(SplitPaneFocus.neighbor(of: c, .left, frames: f, recent: [a, b]) == b, "the nearest, whatever was used last")
        #expect(SplitPaneFocus.neighbor(of: a, .left, frames: f) == nil && SplitPaneFocus.neighbor(of: c, .right, frames: f) == nil)
        #expect(SplitPaneFocus.neighbor(of: b, .up, frames: f) == nil && SplitPaneFocus.neighbor(of: b, .down, frames: f) == nil)
    }

    /// One pane beside two stacked: up and down stay in the stack, and the focus comes back to the stacked pane it left.
    @Test func oneBesideAStack() {
        let f = frames([[a], [b, c]])
        #expect(SplitPaneFocus.neighbor(of: b, .down, frames: f) == c && SplitPaneFocus.neighbor(of: c, .up, frames: f) == b)
        #expect(SplitPaneFocus.neighbor(of: b, .left, frames: f) == a && SplitPaneFocus.neighbor(of: c, .left, frames: f) == a)
        #expect(SplitPaneFocus.neighbor(of: a, .right, frames: f) == b, "none used yet: the top one")
        #expect(SplitPaneFocus.neighbor(of: a, .right, frames: f, recent: [c, b]) == c)
    }

    /// Two side by side over one at full width, the same turned around.
    @Test func rowsOfPanes() {
        let f = frames([[a, b], [c]], .vertical)
        #expect(SplitPaneFocus.neighbor(of: a, .right, frames: f) == b && SplitPaneFocus.neighbor(of: b, .down, frames: f) == c)
        #expect(SplitPaneFocus.neighbor(of: c, .up, frames: f) == a, "none used yet: the left one")
        #expect(SplitPaneFocus.neighbor(of: c, .up, frames: f, recent: [b, a]) == b)
    }

    /// Quadrants: a corner's pane isn't level with the opposite one.
    @Test func quadrants() {
        let f = frames([[a, b], [c, d]])
        #expect(SplitPaneFocus.neighbor(of: a, .right, frames: f, recent: [d]) == c)
        #expect(SplitPaneFocus.neighbor(of: d, .left, frames: f, recent: [a]) == b)
        #expect(SplitPaneFocus.neighbor(of: UUID(), .left, frames: f) == nil)
    }

    /// Every direction has its command, which runs before the page, so the focus moves while typing in one.
    @Test func commands() {
        #expect(SplitPaneFocus.Direction.allCases.map(\.action) == ["focusPaneLeft", "focusPaneRight", "focusPaneUp", "focusPaneDown"])
        for d in SplitPaneFocus.Direction.allCases {
            #expect(SplitPaneFocus.Direction(action: d.action) == d)
            #expect(ShortcutPriority.defaultPriority(for: d.action) == .preferCra)
        }
        #expect(SplitPaneFocus.Direction(action: "focusPane") == nil)
    }
}
