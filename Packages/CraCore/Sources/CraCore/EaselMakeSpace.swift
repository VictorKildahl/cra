import Foundation

/// Arc's space handle on an Easel (#1059), measured in Arc 1.175 (1 Dec 2026, offline copy, 2x captures): with the
/// pointer at the canvas's left edge, a faint line runs across the whole canvas at the pointer's height, with a small
/// handle at its left end, and every item the line crosses or that lies below it shows the selection outline. Dragging
/// the handle moves those items down (or back up) by as much as the drag: room made between what is above and what is
/// below. Nothing is picked meanwhile. Sizes are on screen, whatever the zoom.
extension Easel {
    public enum SpaceHandle {
        /// The pointer this close to the canvas's visible left edge shows the line (Arc showed it 8 pt in, not 100 pt in;
        /// the handle itself is inside this).
        public static let reach: Double = 28
        /// The handle: a rounded square 13 pt across, its left side 11.5 pt in from the edge, centred on the line, a
        /// 2.5 pt ring in the selection blue round black, 4 pt corners.
        public static let size: Double = 13
        public static let inset: Double = 11.5
        public static let ring: Double = 2.5
        public static let corner: Double = 4
        /// The line: black at 10 % (measured #5B5646 over #655D4A), 1 pt.
        public static let lineAlpha: Double = 0.1
        public static let lineWidth: Double = 1

        /// Whether the pointer at `x` is in the handle's reach of the visible left edge at `edge`, `scale` screen points to
        /// a canvas point (the zoom).
        public static func reaches(x: Double, edge: Double, scale: Double = 1) -> Bool {
            let d = (x - edge) * scale
            return d >= 0 && d <= reach
        }

        /// The handle's square in canvas points for a line at `y`.
        public static func frame(edge: Double, y: Double, scale: Double = 1) -> Rect {
            let s = size / scale
            return Rect(x: edge + inset / scale, y: y - s / 2, width: s, height: s)
        }
    }

    /// The items a line at `y` moves (#1059): those it crosses and those below it (y grows down), in drawing order.
    public func movedBySpace(at y: Double) -> [UUID] {
        items.filter { $0.frame.y + $0.frame.height >= y }.map(\.id)
    }

    /// The easel with room made at `y`: the items the line moves, moved down by `dy` (up when negative).
    public func makingSpace(at y: Double, by dy: Double) -> Easel {
        let ids = Set(movedBySpace(at: y))
        var out = self
        for i in out.items.indices where ids.contains(out.items[i].id) { out.items[i] = out.items[i].moved(by: Point(0, dy)) }
        return out
    }
}
