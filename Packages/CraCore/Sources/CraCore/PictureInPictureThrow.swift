import CoreGraphics
import Foundation

/// A two-finger swipe on the Picture in Picture window (Arc: the window follows the fingers; let
/// go with the fingers still it stays there, flicked it is thrown into a corner of the screen,
/// #886). Arc keeps the window either at a frame the user left it at (`absolute`) or in one of the
/// screen's four corners (`screen`). Points, frames and velocities are AppKit screen coordinates: origin at
/// the bottom left, y going up.
public struct PictureInPictureThrow: Sendable {
    public enum Corner: String, Sendable, Equatable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    /// How far back the fingers' last moves count toward the throw's speed.
    public static let sampleWindow: Double = 0.08
    /// How far a throw carries per point/s of speed: UIKit's normal deceleration (0.998 a
    /// millisecond) comes to rest after v · 0.998 / (1 − 0.998) / 1000 = v · 0.499 s.
    public static let projection: CGFloat = 0.998 / (1 - 0.998) / 1000

    /// Where the fingers have the window: after the latest move, ahead of what is on screen.
    public private(set) var frame: CGRect
    /// False while the fingers only rest on the window: lifting them then throws nothing.
    public private(set) var hasMoved = false
    /// The window's frame when the fingers touched down.
    public let startFrame: CGRect
    private let start: Double
    private var samples: [(time: Double, dx: CGFloat, dy: CGFloat, fingerX: CGFloat, fingerY: CGFloat)] = []
    /// The window's origin after each move, for `origin(at:)`.
    private var path: [(time: Double, origin: CGPoint)]
    /// The time between the last few moves (a trackpad sends about 120 a second, unevenly).
    private var gaps: [Double] = []

    /// Where the pointer sits in the window, from its origin, while it rides along with it.
    public let pointer: CGVector?
    /// Where the pointer can ride along: the displays' visible frames. The menu bar and the Dock
    /// lie above the window and would take the scroll events, as the desktop past the edge would.
    public let displays: [CGRect]

    /// The fingers touched down on a window at `frame` at `time` (seconds, any clock), with the
    /// pointer at `pointer` from the window's origin and `displays` the visible frames.
    public init(frame: CGRect, at time: Double, pointer: CGVector? = nil, displays: [CGRect] = []) {
        self.frame = frame
        startFrame = frame
        self.pointer = pointer
        self.displays = displays
        start = time
        path = [(time, frame.origin)]
    }

    /// The fingers moved the window by `dx, dy` at `time`; returns where it is now. With a
    /// `pointer`, the window goes only as far as the pointer can follow it (#516).
    public mutating func move(dx: CGFloat, dy: CGFloat, at time: Double) -> CGRect {
        if dx != 0 || dy != 0 { hasMoved = true }
        let next = reachable(frame.offsetBy(dx: dx, dy: dy))
        let movedX = next.minX - frame.minX, movedY = next.minY - frame.minY
        frame = next
        samples.append((time, movedX, movedY, dx, dy))
        samples.removeAll { $0.time < time - 2 * Self.sampleWindow }

        let last = path[path.count - 1]
        let gap = time - last.time
        if gap > 0.05 {
            // The fingers rested before this move: they were still where they were until just
            // before it, rather than creeping there since the last one.
            path.append((time - (gaps.last ?? 1.0 / 120), last.origin))
        } else if gap > 0 {
            gaps.append(gap)
            if gaps.count > 8 { gaps.removeFirst() }
        }
        path.append((max(time, last.time), frame.origin))
        if path.count > 64 { path.removeFirst(path.count - 64) }
        return frame
    }

    /// `proposed`, held back where it would take the pointer out of `displays`. Scroll events go
    /// to the window under the pointer, and the pointer can't leave the screens: a window that slid
    /// out from under it (or under the menu bar or the Dock) lost the fingers' lift to whatever
    /// was there, and stayed where it was, past the edge, with the pointer hidden (#516). Held
    /// back, the window stops with the pointer still on it, and the lift throws it into a corner.
    private func reachable(_ proposed: CGRect) -> CGRect {
        guard let pointer, !displays.isEmpty else { return proposed }
        let p = CGPoint(x: proposed.minX + pointer.dx, y: proposed.minY + pointer.dy)
        if displays.contains(where: { $0.contains(p) }) { return proposed }
        // Up to the edge of the display the pointer is on (or the nearest one), on its last row
        // or column of points.
        let was = CGPoint(x: frame.minX + pointer.dx, y: frame.minY + pointer.dy)
        guard let d = displays.first(where: { $0.contains(was) })
                ?? displays.min(by: { PictureInPictureLayout.distance(was, $0) < PictureInPictureLayout.distance(was, $1) }) else { return proposed }
        let x = min(max(p.x, d.minX), d.maxX - 1), y = min(max(p.y, d.minY), d.maxY - 1)
        return CGRect(x: x == p.x ? proposed.minX : x - pointer.dx, y: y == p.y ? proposed.minY : y - pointer.dy,
                      width: proposed.width, height: proposed.height)
    }

    /// How far the window on screen runs behind the fingers: the longest of the last few gaps
    /// between moves, so a frame almost always falls between two moves that have both come in.
    public var lag: Double { min(max((gaps.max() ?? 1.0 / 120) + 0.001, 1.0 / 240), 1.0 / 30) }

    /// Where to show the window for a display frame at `time` (the same clock as the moves):
    /// where the fingers had it `lag` earlier, interpolated between the two moves around then.
    /// Moving the window on each move instead puts it wherever the last move left it when the
    /// screen refreshes, so a frame that caught two moves jumps twice as far as one that caught
    /// one, and the window shudders even though the fingers glide. Past the latest move the
    /// window waits for the next one rather than guessing ahead and stepping back.
    public func origin(at time: Double) -> CGPoint {
        let t = time - lag
        guard let after = path.firstIndex(where: { $0.time > t }) else { return path[path.count - 1].origin }
        guard after > 0 else { return path[0].origin }
        let a = path[after - 1], b = path[after]
        let f = CGFloat((t - a.time) / (b.time - a.time))
        return CGPoint(x: a.origin.x + (b.origin.x - a.origin.x) * f, y: a.origin.y + (b.origin.y - a.origin.y) * f)
    }

    /// The window's speed when the fingers lift at `time`: how far it went in the moves of the
    /// last `sampleWindow`, over the time since the move before them. Fingers that rested before
    /// lifting throw nothing.
    public func velocity(at time: Double) -> CGVector {
        guard let first = samples.firstIndex(where: { $0.time >= time - Self.sampleWindow }) else { return .zero }
        let recent = samples[first...]
        let since = first > 0 ? samples[first - 1].time : start
        let span = max(1.0 / 240, time - since)
        return CGVector(dx: recent.reduce(0) { $0 + $1.dx } / span, dy: recent.reduce(0) { $0 + $1.dy } / span)
    }

    /// Where the window's centre would come to rest if it slid on with `velocity`.
    public static func restingCentre(of frame: CGRect, velocity: CGVector) -> CGPoint {
        CGPoint(x: frame.midX + velocity.dx * projection, y: frame.midY + velocity.dy * projection)
    }

    /// The corner of `visible` (a screen's visible frame) nearest to where the window would
    /// come to rest.
    public static func corner(for frame: CGRect, velocity: CGVector, in visible: CGRect) -> Corner {
        let x = abs(velocity.dx), y = abs(velocity.dy)
        let left = x > 0 && x >= 0.55 * y ? velocity.dx < 0 : frame.midX < visible.midX
        let below = y > 0 && y >= 0.55 * x ? velocity.dy < 0 : frame.midY < visible.midY
        switch (left, below) {
        case (true, false): return .topLeft
        case (false, false): return .topRight
        case (true, true): return .bottomLeft
        case (false, true): return .bottomRight
        }
    }

    public var lastMoveTime: Double? {
        samples.last(where: { $0.fingerX != 0 || $0.fingerY != 0 })?.time
    }

    /// Classify the release from the motion of the fingers, even when macOS does not send
    /// momentum to this window. Use input deltas so a bezel or Dock cannot erase the launch.
    /// Trackpad jitter and fingers that slow down or pause before release do not launch.
    public func releaseVelocity(at time: Double) -> CGVector? {
        let recent = samples.filter { $0.time >= time - 0.055 && $0.time <= time }
        guard let first = recent.first, let last = recent.last(where: { $0.fingerX != 0 || $0.fingerY != 0 }),
              time - last.time <= 0.04 else { return nil }
        let dx = recent.reduce(CGFloat.zero) { $0 + $1.fingerX }
        let dy = recent.reduce(CGFloat.zero) { $0 + $1.fingerY }
        let distance = hypot(dx, dy)
        let duration = max(time - first.time + 1.0 / 120, 1.0 / 60)
        guard distance >= 22, distance / duration >= 850 else { return nil }
        return CGVector(dx: dx / duration, dy: dy / duration)
    }

    /// Where a window the fingers let go of at `frame`, with no flick, comes to rest: there, at
    /// `size`, kept `margin` inside `visible` as Arc keeps it (it stopped 10 pt from the screen's
    /// right edge and under the menu bar). A window bigger than `visible` keeps its top left in.
    public static func rest(_ frame: CGRect, size: CGSize, visible: CGRect, margin: CGFloat) -> CGRect {
        let x = max(visible.minX + margin, min(frame.midX - size.width / 2, visible.maxX - margin - size.width))
        let y = min(max(frame.midY - size.height / 2, visible.minY + margin), visible.maxY - margin - size.height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    /// A window of `size` in `corner` of `visible`, `margin` in from both edges (Arc: 10 pt,
    /// the same as its first placement in the top right).
    public static func frame(in corner: Corner, size: CGSize, visible: CGRect, margin: CGFloat) -> CGRect {
        let left = corner == .topLeft || corner == .bottomLeft
        let top = corner == .topLeft || corner == .topRight
        let x = left ? visible.minX + margin : visible.maxX - margin - size.width
        let y = top ? visible.maxY - margin - size.height : visible.minY + margin
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
}

/// The window's flight into its corner: a critically damped spring on its origin that starts
/// at the fingers' speed, so the throw carries on without a jolt and lands without bouncing off
/// the screen's edge.
public struct PictureInPictureFlight: Sendable {
    /// Seconds the spring takes to swing once if undamped (SwiftUI's `response`).
    public static let response: Double = 0.4
    public static let dampingRatio: Double = 1

    public private(set) var position: CGPoint
    public private(set) var velocity: CGVector
    public let target: CGPoint

    public init(from position: CGPoint, velocity: CGVector, to target: CGPoint) {
        self.position = position
        self.velocity = velocity
        self.target = target
    }

    /// Within half a point of the corner and slower than 10 pt/s.
    public var isSettled: Bool {
        abs(position.x - target.x) < 0.5 && abs(position.y - target.y) < 0.5 && hypot(velocity.dx, velocity.dy) < 10
    }

    /// Advances by `dt` seconds (sub-stepped, so a dropped frame doesn't overshoot) and returns
    /// the new origin, the target itself once settled.
    public mutating func step(_ dt: Double) -> CGPoint {
        let stiffness = pow(2 * .pi / Self.response, 2)
        let damping = 4 * .pi * Self.dampingRatio / Self.response
        var left = max(0, min(dt, 0.1))
        while left > 0 {
            let h = min(left, 1.0 / 240)
            left -= h
            let ax = -stiffness * (position.x - target.x) - damping * velocity.dx
            let ay = -stiffness * (position.y - target.y) - damping * velocity.dy
            velocity.dx += ax * h
            velocity.dy += ay * h
            position.x += velocity.dx * h
            position.y += velocity.dy * h
        }
        if isSettled {
            position = target
            velocity = .zero
        }
        return position
    }
}
