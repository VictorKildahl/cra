import CoreGraphics

/// How Settings' member card answers the pointer, as Arc 1.176.0's membership card does. Measured on a recording of
/// Arc (4 Dec 2026, 169 frames): over the card it grows 5 % and turns about both of its axes, so that the corner under
/// the pointer comes toward the viewer. The turn grows in step with the pointer's distance from the middle, to 2° at
/// an edge with SwiftUI's default perspective (the eye one card height away), and keeps up with the pointer. A broad,
/// soft light washes over the art, more of it on the pointer's side. Off the card, the card eases back flat in about
/// 0.3 s and the light fades more slowly. Arc draws no shadow under the card, flat or turned.
public struct MemberCardTilt: Equatable, Sendable {
    /// Degrees about the card's vertical axis; positive brings its right edge toward the viewer.
    public let yaw: Double
    /// Degrees about the card's horizontal axis; positive brings its top edge toward the viewer.
    public let pitch: Double
    /// The card's size against its flat size.
    public let scale: Double
    /// The middle of the light, in the card's unit square (origin at the top left).
    public let light: CGPoint
    /// How much of the light shows: 1 with the pointer on the card, 0 off it.
    public let lightStrength: Double

    /// The turn, in degrees, with the pointer on an edge of the card.
    public static let edgeTurn = 2.0
    public static let hoverScale = 1.05
    /// White at this opacity in the middle of the light, fading to none `lightReach` card widths away. With the
    /// pointer near it, Arc's art goes about a quarter of the way to white in its blue (+30 to +74 of 255), and less
    /// with the pointer far from it.
    public static let lightOpacity = 0.35
    public static let lightReach = 1.2
    /// Seconds to grow and turn when the pointer comes onto the card, and to ease back flat when it leaves.
    public static let settle = 0.3
    /// Seconds a turn takes to catch up with the moving pointer, and the light to come up.
    public static let follow = 0.1
    /// Seconds the light takes to fade once the pointer leaves.
    public static let lightFade = 0.8

    /// The card before the pointer first comes onto it.
    public static let flat = MemberCardTilt(yaw: 0, pitch: 0, scale: 1, light: CGPoint(x: 0.5, y: 0.5), lightStrength: 0)

    public init(yaw: Double, pitch: Double, scale: Double, light: CGPoint, lightStrength: Double) {
        self.yaw = yaw
        self.pitch = pitch
        self.scale = scale
        self.light = light
        self.lightStrength = lightStrength
    }

    /// The card with the pointer at `point`, in the card's flat frame of `size` (origin at the top left). A point past
    /// an edge turns the card as the edge does. With Reduce Motion the card stays flat and at its size, and the light
    /// shows, still, in its middle; so does a card with no size yet.
    public static func hovered(at point: CGPoint, in size: CGSize, reduceMotion: Bool) -> MemberCardTilt {
        guard !reduceMotion, size.width > 0, size.height > 0 else {
            return MemberCardTilt(yaw: 0, pitch: 0, scale: 1, light: CGPoint(x: 0.5, y: 0.5), lightStrength: 1)
        }
        let x = min(max(point.x / size.width, 0), 1)
        let y = min(max(point.y / size.height, 0), 1)
        return MemberCardTilt(yaw: edgeTurn * (2 * x - 1), pitch: edgeTurn * (1 - 2 * y), scale: hoverScale,
                              light: CGPoint(x: x, y: y), lightStrength: 1)
    }

    /// The pointer gone: flat and at its size again, and the light fading where it was, so it doesn't slide away.
    public var left: MemberCardTilt {
        MemberCardTilt(yaw: 0, pitch: 0, scale: 1, light: light, lightStrength: 0)
    }

    /// The card as drawn with Reduce Motion on or off. On, it is flat and at its size, and its light shows, still, in
    /// its middle, as strong as it is; off, it is as the pointer turned it. The view keeps what the pointer did and
    /// draws it through this, so Reduce Motion turned on or off with the pointer resting on the card shows at once.
    public func drawn(reduceMotion: Bool) -> MemberCardTilt {
        guard reduceMotion else { return self }
        return MemberCardTilt(yaw: 0, pitch: 0, scale: 1, light: CGPoint(x: 0.5, y: 0.5), lightStrength: lightStrength)
    }

    /// Whether the pointer at `point`, in the card's flat frame of `size` (origin at the top left), is on the card.
    /// Coming onto the card starts on the flat card. Once it is up (`hovered`), the pointer is on it for as long as
    /// it is on the card as drawn there, grown and turned toward it, as it turns at that point; so near an edge, in
    /// the band the card grew into, the card stays up and turned as at its edge. Arc reads only the flat card, and
    /// drops its card there while the pointer is still on it.
    public static func isOnCard(_ point: CGPoint, in size: CGSize, hovered: Bool, reduceMotion: Bool) -> Bool {
        func holds(_ r: CGRect) -> Bool { (r.minX...r.maxX).contains(point.x) && (r.minY...r.maxY).contains(point.y) }
        if holds(CGRect(origin: .zero, size: size)) { return true }
        return hovered && holds(Self.hovered(at: point, in: size, reduceMotion: reduceMotion).frame(in: size))
    }

    /// The card as drawn with this tilt, as the smallest rectangle around it, in its flat frame of `size` (origin at
    /// the top left). It grows by `scale` about its middle, and each turn brings an edge toward the eye, which SwiftUI
    /// puts as far from the card as its longer side, so that edge draws larger and the other one smaller.
    public func frame(in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: size) }
        let eye = max(size.width, size.height)
        let yaw = self.yaw * .pi / 180, pitch = self.pitch * .pi / 180
        let corners = [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)].map { sx, sy in
            var x = sx * size.width / 2 * scale, y = sy * size.height / 2 * scale
            // About the vertical axis first: a positive yaw brings the right edge (x > 0) toward the eye.
            var near = eye / (eye - x * sin(yaw))
            (x, y) = (x * cos(yaw) * near, y * near)
            // Then about the horizontal axis: a positive pitch brings the top edge (y < 0) toward the eye.
            near = eye / (eye + y * sin(pitch))
            (x, y) = (x * near, y * cos(pitch) * near)
            return CGPoint(x: size.width / 2 + x, y: size.height / 2 + y)
        }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        return CGRect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
    }

    /// How far past its flat frame of `size` the card draws at most, grown and turned toward a corner: the margin
    /// around the flat card in which a view has to read the pointer.
    public static func reach(in size: CGSize) -> CGFloat {
        let corner = hovered(at: .zero, in: size, reduceMotion: false).frame(in: size)
        return max(-corner.minX, -corner.minY)
    }
}
