import CoreGraphics

/// Where a see-through window's behind-window blur can be left out (#1402). A Space with a translucent theme lays
/// the blur under the whole window, though a page card's opaque fill hides it everywhere but in the margins, the
/// sidebar and the cards' rounded corners. Under the page the blur only costs: a playing video redraws the page
/// every frame, and the window server then built the blur under it again each time, about doubling its GPU time
/// on a YouTube video against a gradient theme on the reporter's Mac.
///
/// A hole is a card's opaque fill inset by its corner radius on every side, so the blur still runs under every
/// rounded corner and a little past the fill's straight edges. None while the cards move (a sidebar slide, an
/// animation on a card): a hole that trailed its card would show the desktop sharp for a frame.
public enum BackdropCutout {
    /// A card's fill under its page: its frame in the window's backdrop coordinates, the radius of its corners,
    /// and whether it hides what is behind it (a page of Cra's own that lets the backdrop through, an Easel,
    /// does not; neither does a card without a page, Arc's translucent empty card).
    public struct Fill: Equatable, Sendable {
        public var frame: CGRect
        public var cornerRadius: Double
        public var opaque: Bool

        public init(frame: CGRect, cornerRadius: Double, opaque: Bool) {
            self.frame = frame
            self.cornerRadius = cornerRadius
            self.opaque = opaque
        }
    }

    /// The parts of `bounds` that can go without the blur, in the same coordinates.
    public static func holes(fills: [Fill], bounds: CGRect, moving: Bool) -> [CGRect] {
        guard !moving else { return [] }
        return fills.compactMap { fill -> CGRect? in
            guard fill.opaque else { return nil }
            let inset = max(0, fill.cornerRadius)
            let hole = fill.frame.insetBy(dx: inset, dy: inset).intersection(bounds)
            guard !hole.isNull, hole.width >= 1, hole.height >= 1 else { return nil }
            return hole
        }
    }

    /// `bounds` without the holes, as few rectangles as the holes allow: one band per run of rows the holes cross
    /// the same way, split around the holes in it. With no hole it is `bounds` itself.
    public static func strips(bounds: CGRect, holes: [CGRect]) -> [CGRect] {
        let cuts = holes.map { $0.intersection(bounds) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        guard !cuts.isEmpty else { return bounds.isEmpty ? [] : [bounds] }
        let ys = Set([bounds.minY, bounds.maxY] + cuts.flatMap { [$0.minY, $0.maxY] }).sorted()
        var strips: [CGRect] = []
        for (y0, y1) in zip(ys, ys.dropFirst()) where y1 > y0 {
            // The holes crossing this band, left to right; the band's free spans lie between them.
            let crossing = cuts.filter { $0.minY < y1 && $0.maxY > y0 }.sorted { $0.minX < $1.minX }
            var x = bounds.minX
            var spans: [(Double, Double)] = []
            for cut in crossing {
                if cut.minX > x { spans.append((x, cut.minX)) }
                x = max(x, cut.maxX)
            }
            if bounds.maxX > x { spans.append((x, bounds.maxX)) }
            for (x0, x1) in spans {
                let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                // A band the holes leave the same way as the band above it grows that strip instead.
                if let i = strips.lastIndex(where: { $0.minX == rect.minX && $0.width == rect.width && $0.maxY == rect.minY }) {
                    strips[i].size.height += rect.height
                } else {
                    strips.append(rect)
                }
            }
        }
        return strips
    }
}
