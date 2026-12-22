import CoreGraphics
import Foundation

/// Two panes of a split trade places: the pane menu's "Swap Panes" (two panes) or "Swap With ▸" (more), and a pane
/// dragged by its toolbar onto another pane (Arc reorders panes that way: `SplitViewController.DragSourceState`).
/// The places keep their sizes and the panes move between them, so a 70 | 30 split swapped is still 70 | 30 with the
/// pages the other way round (Discord, nvestor 8 Dec 2026: "how do I swap the position when in split view?").
public enum SplitPaneSwap {
    /// The split after `a` and `b` traded places, nil when either isn't one of its panes or they are the same pane.
    /// `children` are the split's panes in order; the widths, the stacks' lines and their panes' shares follow the places.
    public static func swapped(_ data: SplitData, children: [UUID], _ a: UUID, _ b: UUID) -> (children: [UUID], data: SplitData)? {
        guard a != b, let i = children.firstIndex(of: a), let j = children.firstIndex(of: b) else { return nil }
        var order = children
        order.swapAt(i, j)
        var out = data
        swapValues(&out.widthFactors, a, b)
        if var stacks = out.stacks {
            stacks.lines = stacks.lines.map { line in line.map { $0 == a ? b : $0 == b ? a : $0 } }
            swapValues(&stacks.paneFactors, a, b)
            out.stacks = stacks
        }
        // A grid keeps its column and row sizes: they belong to the places already.
        return (order, out)
    }

    private static func swapValues(_ dict: inout [UUID: Double], _ a: UUID, _ b: UUID) {
        let va = dict[a], vb = dict[b]
        dict[a] = vb
        dict[b] = va
    }

    /// What the pane menu of `pane` offers: one "Swap Panes" row for a split of two (with the other pane), else a
    /// "Swap With" submenu of the other panes in order. Nothing when the pane isn't in a split of two or more.
    public enum MenuEntry: Equatable {
        case swap(with: UUID)
        case swapWith([UUID])
    }

    public static let swapTitle = L10n.tr("Swap Panes")
    public static let swapWithTitle = L10n.tr("Swap With")

    public static func menuEntry(pane: UUID, children: [UUID]) -> MenuEntry? {
        guard children.count >= 2, children.contains(pane) else { return nil }
        let others = children.filter { $0 != pane }
        return others.count == 1 ? .swap(with: others[0]) : .swapWith(others)
    }

    /// A pane's toolbar dragged this far (points) starts moving the pane instead of being a click.
    public static let dragThreshold: CGFloat = 3

    /// Where a pane dragged by its toolbar would go if let go at `point`: the other pane under it, else nil (over its
    /// own pane, a gap or outside the panes it goes back). `frames` are the panes' frames in the same coordinates.
    public static func dropTarget(at point: CGPoint, dragged: UUID, frames: [UUID: CGRect]) -> UUID? {
        frames.first { $0.key != dragged && $0.value.contains(point) }?.key
    }
}

/// The tick a divider drag gives when it snaps panes to equal sizes: once as it snaps, not again while it stays
/// snapped, and not at all for a drag that starts snapped until it has left the snap (Discord, nvestor 8 Dec 2026:
/// the 50/50 snap was there but nobody could feel it).
public struct SplitSnapTick: Equatable, Sendable {
    private var wasSnapped: Bool

    /// `startsSnapped`: the panes were already equal when the drag began.
    public init(startsSnapped: Bool) { wasSnapped = startsSnapped }

    /// True when this step of the drag should tick.
    public mutating func offer(snapped: Bool) -> Bool {
        defer { wasSnapped = snapped }
        return snapped && !wasSnapped
    }
}
