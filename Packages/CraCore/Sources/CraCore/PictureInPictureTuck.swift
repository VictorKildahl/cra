import CoreGraphics

/// The Picture in Picture window tucked away past the left or right edge of the screen, all but a strip of it, with the
/// video playing on (#2680). Behind a setting that's off by default (`AppSettings.pictureInPictureTucksAway`): Arc's
/// code has an `offscreen` stash, but its window always came back from a drag, into the nearest corner (#332).
///
/// Dragged well past the edge, with the mouse or two fingers, the window tucks away there. A click on the strip, or a drag of it into the screen, brings
/// the window back where it was, at the size it had. AppKit screen coordinates (y up).
public struct PictureInPictureTuck: Equatable, Sendable {
    public enum Side: String, Equatable, Sendable { case left, right }

    /// How much of the window stays in sight.
    public static let strip: CGFloat = 24
    /// A window let go with this share of its width past the edge tucks away; with less it springs into a corner.
    public static let reach: CGFloat = 1.0 / 3
    /// The pointer this near the screen's edge pushes the window against it, wherever in the window it holds it: held near
    /// the edge it goes to, the window can't get a third past it.
    static let push: CGFloat = 2

    public let side: Side
    /// The window's frame while it's tucked away.
    public let frame: CGRect
    /// Where it comes back to, on the display it is tucked away on.
    public let home: CGRect

    /// The window let go at `frame` by a drag that began with it at `start` (on the display `from`): tucked away, or nil
    /// when it wasn't dragged far enough past the left or right edge. An edge with another display beyond it isn't one.
    public init?(dropping frame: CGRect, start: CGRect, from: PictureInPictureLayout.Display? = nil, pointer: CGPoint?,
                 displays: [PictureInPictureLayout.Display]) {
        guard !frame.isEmpty, let d = PictureInPictureLayout.display(holding: frame, in: displays) else { return nil }
        let left = d.frame.minX - frame.minX, right = frame.maxX - d.frame.maxX
        let side: Side = right >= left ? .right : .left
        let past = max(left, right)
        let pushed = pointer.map { side == .right ? $0.x >= d.frame.maxX - Self.push : $0.x <= d.frame.minX + Self.push } ?? false
        guard past > 0, pushed || past >= frame.width * Self.reach else { return nil }
        let size = PictureInPictureLayout.size(frame.size, movedFrom: from, onto: d)
        self.init(side, at: frame.midY - size.height / 2, home: start, size: size, on: d, displays: displays)
    }

    /// Two fingers let go of the window: tucked away by the mouse drag's rule, held still or not. Still moving at `velocity`
    /// they flick it, which goes to a corner instead unless it went past the edge it was heading for. Their pointer stops at
    /// the Dock (`PictureInPictureThrow`), so against a Dock at that side the window counts as pushed against the edge.
    public init?(lifting swipe: PictureInPictureThrow, velocity: CGVector?, from: PictureInPictureLayout.Display? = nil,
                 displays: [PictureInPictureLayout.Display]) {
        if let velocity, abs(velocity.dy) > abs(velocity.dx) { return nil }
        var frame = swipe.frame
        var pointer = swipe.pointer.map { CGPoint(x: swipe.frame.minX + $0.dx, y: swipe.frame.minY + $0.dy) }
        if let p = pointer, let d = displays.first(where: { $0.visible.contains(p) }) {
            let dock = p.x >= d.visible.maxX - Self.push ? d.frame.maxX - d.visible.maxX
                : p.x <= d.visible.minX + Self.push ? d.frame.minX - d.visible.minX : 0
            frame = frame.offsetBy(dx: dock, dy: 0)
            pointer = CGPoint(x: p.x + dock, y: p.y)
        }
        self.init(dropping: frame, start: swipe.startFrame, from: from, pointer: pointer, displays: displays)
        if let velocity, (velocity.dx > 0) != (side == .right) { return nil }
    }

    private init?(_ side: Side, at y: CGFloat, home: CGRect, size: CGSize, on d: PictureInPictureLayout.Display, displays: [PictureInPictureLayout.Display]) {
        // Measured from the visible frame, so a Dock on that side doesn't cover the strip.
        let x = side == .right ? d.visible.maxX - Self.strip : d.visible.minX + Self.strip - size.width
        let room = d.visible.insetBy(dx: 0, dy: PictureInPictureLayout.edgeMargin)
        let tucked = CGRect(x: x, y: PictureInPictureLayout.fit(CGRect(x: x, y: y, width: size.width, height: size.height), into: room).minY,
                            width: size.width, height: size.height)
        guard !displays.contains(where: { $0.frame != d.frame && PictureInPictureLayout.overlap($0.frame, tucked) > 0 }) else { return nil }
        self.side = side
        self.frame = tucked
        self.home = Self.back(to: home, size: size, side: side, beside: tucked, on: d, displays: displays)
    }

    /// `home` at `size` with its top left where it was, inside the display. The drag came from another display: beside the
    /// strip instead, so the window comes back where the user is looking.
    private static func back(to home: CGRect, size: CGSize, side: Side, beside tucked: CGRect, on d: PictureInPictureLayout.Display,
                             displays: [PictureInPictureLayout.Display]) -> CGRect {
        if home.size == size, d.frame.contains(home) { return home }
        if PictureInPictureLayout.display(holding: home, in: displays)?.frame == d.frame {
            return PictureInPictureLayout.fit(CGRect(x: home.minX, y: home.maxY - size.height, width: size.width, height: size.height), into: d.visible)
        }
        let margin = PictureInPictureLayout.edgeMargin
        let x = side == .right ? d.visible.maxX - margin - size.width : d.visible.minX + margin
        return PictureInPictureLayout.fit(CGRect(x: x, y: tucked.minY, width: size.width, height: size.height), into: d.visible)
    }

    public enum Outcome: Equatable, Sendable {
        /// Tucked away (again, or on the other side).
        case tucked(PictureInPictureTuck)
        /// Back into the screen, to this frame.
        case back(CGRect)
        /// Dragged wholly onto the screen: it rests as any drag does.
        case free
    }

    /// The strip was dragged and the window let go at `frame`. Pulled in by a strip's width it comes back; less, or along
    /// the edge, and it stays tucked away.
    public func dropped(at frame: CGRect, pointer: CGPoint?, displays: [PictureInPictureLayout.Display]) -> Outcome {
        if let other = Self(dropping: frame, start: home, pointer: pointer, displays: displays), other.side != side { return .tucked(other) }
        if PictureInPictureLayout.landing(afterDropping: frame, displays: displays) == nil { return .free }
        let pulled = side == .right ? self.frame.minX - frame.minX : frame.minX - self.frame.minX
        if pulled < Self.strip, let d = PictureInPictureLayout.display(holding: home, in: displays),
           let again = Self(side, at: frame.minY, home: home, size: frame.size, on: d, displays: displays) { return .tucked(again) }
        return .back(home)
    }

    /// The displays changed, or the video did and the window with it, now `size`: tucked away as before, or back when the
    /// edge is gone (another display is beyond it now).
    public func settled(size: CGSize, displays: [PictureInPictureLayout.Display]) -> Outcome {
        guard let d = PictureInPictureLayout.display(holding: home, in: displays) else { return .back(home) }
        let size = PictureInPictureLayout.size(size, movedFrom: nil, onto: d)
        if let again = Self(side, at: frame.minY, home: home, size: size, on: d, displays: displays) { return .tucked(again) }
        return .back(Self.back(to: home, size: size, side: side, beside: frame, on: d, displays: displays))
    }
}
