import CoreGraphics

/// A two-finger pinch on the Picture in Picture window resizes it, as Arc's does (#534): fingers
/// apart make it larger, together smaller, smoothly and in the video's shape, inside the same
/// limits as a resize from an edge. The window grows and shrinks around the point under the cursor and stays
/// on its display when released. A free window eases into a nearby edge. During a pinch
/// the frame can briefly pass the visible edge before settling back. Frames are AppKit
/// screen coordinates: origin at the bottom left, y going up.
public struct PictureInPicturePinch: Sendable {
    public let startFrame: CGRect
    private let anchor: CGPoint
    private let cornerReference: CGRect?
    private let gain: CGFloat
    private let sideSpill: CGFloat
    private let verticalSpill: CGFloat

    /// A smaller finger movement reaches the same width, to match Arc's more responsive
    /// gesture. Apply the gain multiplicatively so reversing a gesture undoes the zoom.
    public static let trackpadGain: CGFloat = 1.4
    public static let trackpadSideSpill: CGFloat = 26
    public static let trackpadVerticalSpill: CGFloat = 20
    /// How much larger the fingers have made the window so far: 1 at the start, 2 twice as wide.
    public private(set) var scale: CGFloat = 1

    /// The fingers touched down on a window at `frame`. The point under the cursor is
    /// normalized in that frame and stays fixed for the duration of this gesture.
    public init(frame: CGRect, anchor: CGPoint = CGPoint(x: 0.5, y: 0.5), cornerReference: CGRect? = nil,
                tracksElasticEdges: Bool = false) {
        startFrame = frame
        self.cornerReference = cornerReference
        gain = tracksElasticEdges ? Self.trackpadGain : 1
        sideSpill = tracksElasticEdges ? Self.trackpadSideSpill : 0
        verticalSpill = tracksElasticEdges ? Self.trackpadVerticalSpill : 0
        self.anchor = CGPoint(x: anchor.x.isFinite ? min(max(anchor.x, 0), 1) : 0.5,
                              y: anchor.y.isFinite ? min(max(anchor.y, 0), 1) : 0.5)
    }

    /// The fingers moved apart by `magnification` (AppKit's `NSEvent.magnification`: 0.1 is 10 %
    /// larger, -0.1 is 10 % smaller, each event relative to the one before); returns the window's
    /// frame now, on a display whose visible frame is `visible`, sized inside `minSize` and
    /// `maxSize` (`PictureInPictureLayout.sizeLimits`). The scale stops where the window does, so
    /// fingers that went on past a limit take the window back as soon as they turn.
    public mutating func magnify(by magnification: CGFloat, minSize: CGSize, maxSize: CGSize, visible: CGRect) -> CGRect {
        guard startFrame.width > 0, startFrame.height > 0 else { return startFrame }
        let range = widthRange(minSize: minSize, maxSize: maxSize, visible: visible)
        if magnification.isFinite { scale *= pow(max(1 + magnification, 0.01), gain) }
        scale = min(max(scale, range.lowerBound / startFrame.width), range.upperBound / startFrame.width)
        return frame(atWidth: startFrame.width * scale, minSize: minSize, maxSize: maxSize, visible: visible)
    }

    private func widthRange(minSize: CGSize, maxSize: CGSize, visible: CGRect) -> ClosedRange<CGFloat> {
        let s = startFrame
        let aspect = s.width / s.height
        let m = margins(in: visible)
        // The display's room less the gaps the window keeps to its edges.
        let roomW = visible.width - m.left - m.right, roomH = visible.height - m.bottom - m.top
        let lo = max(minSize.width, minSize.height * aspect)
        let hi = max(lo, min(maxSize.width, maxSize.height * aspect, roomW, roomH * aspect))
        return lo...hi
    }

    /// Distinguish the corner landing position from a window that happens to be nearby.
    /// AppKit may round coordinates when centring and moving between screens.
    private func dockedCorner(in visible: CGRect) -> (right: Bool, top: Bool)? {
        let s = cornerReference ?? startFrame
        func docked(_ gap: CGFloat) -> Bool {
            abs(gap - PictureInPictureLayout.edgeMargin) <= 1 || abs(gap) <= 1
        }
        let left = docked(s.minX - visible.minX), right = docked(visible.maxX - s.maxX)
        let bottom = docked(s.minY - visible.minY), top = docked(visible.maxY - s.maxY)
        guard left != right, bottom != top else { return nil }
        return (right, top)
    }

    public func isCornerDocked(in visible: CGRect) -> Bool {
        dockedCorner(in: visible) != nil
    }

    /// A docked window's resting frame stays in the corner. During the gesture its displayed
    /// frame follows the pointer, and on release the caller smoothly reduces that pull to zero.
    public func frame(atWidth proposed: CGFloat, minSize: CGSize, maxSize: CGSize,
                      visible: CGRect, cornerPull: CGFloat = 0) -> CGRect {
        let s = startFrame
        guard s.width > 0, s.height > 0 else { return s }
        let range = widthRange(minSize: minSize, maxSize: maxSize, visible: visible)
        let width = min(max(proposed, range.lowerBound), range.upperBound)
        let m = margins(in: visible)
        let h = width * s.height / s.width
        let minX = visible.minX + m.left, maxX = visible.maxX - m.right
        let minY = visible.minY + m.bottom, maxY = visible.maxY - m.top
        let w = min(width.rounded(), max(1, (maxX - minX).rounded(.down)))
        let height = min((w * s.height / s.width).rounded(), max(1, (maxY - minY).rounded(.down)))
        let pull = min(max(cornerPull, -0.04), 1)
        if let corner = dockedCorner(in: visible) {
            let restX = corner.right ? maxX - w : minX
            let restY = corner.top ? maxY - height : minY
            let dw = s.width - w, dh = s.height - height
            let previousX = cornerReference.map { s.minX - $0.minX } ?? 0
            let previousY = cornerReference.map { s.minY - $0.minY } ?? 0
            // The last points toward the physical display edge give
            // progressively, rather than abruptly hitting a hard wall.
            func rubber(_ offset: CGFloat, towardPositive: Bool, gap: CGFloat) -> CGFloat {
                let outward = towardPositive ? offset : -offset
                guard outward > 0 else { return offset }
                let softened = gap > 0 ? gap * outward / (gap + outward) : 0
                return towardPositive ? softened : -softened
            }
            func unbend(_ shown: CGFloat, towardPositive: Bool, gap: CGFloat) -> CGFloat {
                let outward = towardPositive ? shown : -shown
                guard outward > 0, gap > 0 else { return shown }
                let raw = gap * outward / max(0.25, gap - outward)
                return towardPositive ? raw : -raw
            }
            // Catch a still-moving resize from the actual displayed position.
            let gapX = (corner.right ? m.right : m.left) + sideSpill
            let gapY = (corner.top ? m.top : m.bottom) + verticalSpill
            let offsetX = unbend(previousX, towardPositive: corner.right, gap: gapX) + dw * (anchor.x - (corner.right ? 1 : 0))
            let offsetY = unbend(previousY, towardPositive: corner.top, gap: gapY) + dh * (anchor.y - (corner.top ? 1 : 0))
            let x = restX + rubber(offsetX * pull, towardPositive: corner.right, gap: gapX)
            let y = restY + rubber(offsetY * pull, towardPositive: corner.top, gap: gapY)
            return CGRect(x: max(visible.minX - sideSpill, min(x.rounded(), visible.maxX - w + sideSpill)),
                          y: max(visible.minY - verticalSpill, min(y.rounded(), visible.maxY - height + verticalSpill)),
                          width: w, height: height)
        }
        let x = s.minX + (s.width - width) * anchor.x
        let y = s.minY + (s.height - h) * anchor.y
        // While animating, extend the working rectangle on all four sides. At rest
        // pull is zero and the old limits (including the original margins) apply.
        let side = (sideSpill * max(0, pull)).rounded(.down)
        let vertical = (verticalSpill * max(0, pull)).rounded(.down)
        let ox = Self.easeToEdge(x, lower: minX - side, upper: maxX - width + side, travel: abs(s.width - width))
        let oy = Self.easeToEdge(y, lower: minY - vertical, upper: maxY - h + vertical, travel: abs(s.height - h))
        return CGRect(x: max(minX - side, min(ox.rounded(), maxX - w + side)),
                      y: max(minY - vertical, min(oy.rounded(), maxY - height + vertical)), width: w, height: height)
    }

    /// A hard clamp changes the window's speed abruptly the instant it hits a margin.
    /// Round that corner of the trajectory on each axis, without changing the usable bounds.
    /// Limit the blend by the distance resized: even a window already on the edge must not
    /// shift when the fingers first touch it, or when they return to the original size.
    private static func easeToEdge(_ value: CGFloat, lower: CGFloat, upper: CGFloat, travel: CGFloat) -> CGFloat {
        guard upper > lower else { return lower }
        let zone = min(36, travel, (upper - lower) / 2)
        func easedDistance(_ d: CGFloat) -> CGFloat {
            guard zone > 0 else { return max(0, d) }
            if d <= -zone { return 0 }
            if d >= zone { return d }
            let t = (d + zone) / (2 * zone)
            return zone * t * t
        }
        let eased = value <= (lower + upper) / 2
            ? lower + easedDistance(value - lower)
            : upper - easedDistance(upper - value)
        return eased
    }

    /// The gaps the window keeps to the visible frame's edges while it grows: the one it had,
    /// up to the 10 pt a corner leaves (`PictureInPictureLayout.edgeMargin`); none where it was
    /// already at or past the edge.
    func margins(in v: CGRect) -> (left: CGFloat, right: CGFloat, bottom: CGFloat, top: CGFloat) {
        let s = cornerReference ?? startFrame, cap = PictureInPictureLayout.edgeMargin
        func gap(_ d: CGFloat) -> CGFloat { min(max(d, 0), cap) }
        return (gap(s.minX - v.minX), gap(v.maxX - s.maxX), gap(s.minY - v.minY), gap(v.maxY - s.maxY))
    }
}
