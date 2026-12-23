import CoreGraphics
import Foundation

/// The panes of a split sliding to their new places when they are rearranged (a pane dragged by its bar onto another,
/// Swap Panes in a pane's menu, the split's tabs reordered in the sidebar), instead of changing places in one frame.
/// It moves as the room a dragged tab opens does (`SplitPaneLayout.Constants.dropSlotDuration` and `dropSlotCurve`).
///
/// It holds only where the panes started and how far along they are. Where they go is the layout's to say at every
/// step, so a window resized or a divider moved under a slide still ends in the right place, and a pane that turns
/// back halfway starts from where it is on screen.
public struct SplitPaneSlide: Equatable, Sendable {
    public let from: [UUID: CGRect]
    public let duration: TimeInterval
    /// The share of the way done, eased: 0 as it starts, 1 at its end.
    public private(set) var progress: Double = 0
    private var clock: SettleClock

    public init(from: [UUID: CGRect], started: TimeInterval, duration: TimeInterval = SplitPaneLayout.Constants.dropSlotDuration) {
        self.from = from
        self.duration = duration
        clock = SettleClock(started: started)
    }

    /// Whether going from `old` panes to `new` ones only rearranges them: the same panes, in another order. A pane
    /// added or closed still lands in one frame, as in Arc.
    public static func applies(from old: [UUID], to new: [UUID]) -> Bool {
        old.count > 1 && old != new && old.count == new.count && Set(old) == Set(new)
    }

    /// Moves on to the display's frame at `frame`, `interval` after the one before. False once the slide is over.
    public mutating func advance(toFrame frame: TimeInterval, interval: TimeInterval) -> Bool {
        let t = clock.elapsed(atFrame: frame, interval: interval)
        guard duration > 0, t < duration else { progress = 1; return false }
        let c = SplitPaneLayout.Constants.dropSlotCurve
        progress = SidebarMotion.progress(at: t, curve: (c[0], c[1], c[2], c[3]), duration: duration)
        return true
    }

    /// Where pane `id` is now on its way to `target`.
    public func frame(of id: UUID, to target: CGRect) -> CGRect {
        guard let start = from[id] else { return target }
        return SidebarSlidePage.frame(from: start, to: target, progress: progress)
    }

    /// Where a page sits in its sliding pane, in an area (y up) `areaHeight` high now. The page has the size it ends
    /// up with from the start, so it lays out once, and keeps its top under the pane's bar as the pane's height changes.
    public static func pageBounds(final size: CGSize, areaHeight: CGFloat) -> CGRect {
        CGRect(x: 0, y: areaHeight - size.height, width: size.width, height: size.height)
    }
}
