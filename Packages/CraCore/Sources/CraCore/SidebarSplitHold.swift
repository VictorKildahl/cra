import Foundation

/// A tab dragged onto another tab's middle in the sidebar offers a split only after resting there
/// (#942). Arc's sidebar waits for `splitDropTargetDelaySatisfied` before it shows
/// `SplitDragPreviewView` (Arc 1.174.3 strings); until then the row is a place to reorder to, as its
/// top and bottom are. Cra offered the split the moment the pointer reached the middle, so a tab
/// moved down the list kept turning rows into split previews.
///
/// The delay: #1125's Arc recording shows the preview 13 frames at 60 fps (about 0.22 s) after the
/// pointer leaves the row's top quarter for its middle. Cra had taken 1 s from #942's "1-2 seconds",
/// a guess its recording never held long enough to check.
public struct SidebarSplitHold: Equatable, Sendable {
    public static let delay: TimeInterval = 0.2
    /// A microsecond: a rest of exactly `delay` is held at any uptime. 0.2 isn't exact in binary, so (t + 0.2) - t
    /// falls a hair short of it for many t (0.19999999999708962 at 65,536 s up).
    static let slack: TimeInterval = 1e-6

    /// The tab whose middle the pointer rests on, and since when.
    public private(set) var row: UUID?
    public private(set) var since: TimeInterval = 0

    public init() {}

    /// The pointer is over `row`'s middle (nil: anywhere else) at `now`. True once it has stayed on
    /// that row's middle for `delay`. Another row, or leaving the middle, starts over.
    public mutating func over(_ row: UUID?, at now: TimeInterval) -> Bool {
        guard let row else {
            self.row = nil
            return false
        }
        if row != self.row {
            self.row = row
            since = now
        }
        return now - since >= Self.delay - Self.slack
    }

    /// Seconds left before the split shows, for a drag that rests without moving; nil when no tab's
    /// middle is held.
    public func remaining(at now: TimeInterval) -> TimeInterval? {
        guard row != nil else { return nil }
        return max(0, Self.delay - (now - since))
    }
}

/// How a sidebar row's drag image follows the pointer (#942): at the row's own size the whole drag,
/// as Arc's does. #942's recordings, same scale: Arc's dragged row has the row's text width (317 px
/// against 317); Cra's shrank to 83 % (293 against 354, a 240 pt row) within 0.1 s of the pointer
/// leaving the row. AppKit shrinks a drag's `.icon` image component, which setDraggingFrame(_:contents:)
/// makes, to 200 pt wide once the pointer leaves the source view (measured on macOS 26: a 312 pt row
/// became 200 pt, the drag formation made no difference, a component with another key kept 312 pt).
public enum SidebarDragImage {
    /// The image against the row it was taken from.
    public static let scale: Double = 1
    /// The image component's key: anything but AppKit's "icon".
    public static let componentKey = "row"
}
