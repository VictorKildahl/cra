import CoreGraphics

/// A two-finger swipe over a toast sends it away, as Arc's do (#1966; Arc's toast window is swipeToDismissAtEdge):
/// toward the edge it sits at, the right one for Cra's toast at the page's top right, or up. The fingers' travel adds
/// up through one gesture, from the fingers touching until they lift, and the toast goes once it is `distance` that
/// way. Toward the page's middle or down it stays. Momentum after the lift doesn't count.
public struct ToastSwipe: Equatable, Sendable {
    /// How far the fingers go toward the edge, or up, before the toast goes (points).
    public static let distance: CGFloat = 24

    /// The fingers' travel in this gesture: + right, + up.
    public private(set) var right: CGFloat = 0
    public private(set) var up: CGFloat = 0

    public init() {}

    /// The fingers touch: a new gesture.
    public mutating func begin() { right = 0; up = 0 }

    /// One scroll event's fingers' travel; whether the toast goes now.
    public mutating func add(right dx: CGFloat, up dy: CGFloat) -> Bool {
        right += dx
        up += dy
        return dismisses
    }

    public var dismisses: Bool { right >= Self.distance || up >= Self.distance }

    /// The fingers' travel from a scroll event's deltas (AppKit's scrollingDeltaX and Y). With natural scrolling (the
    /// deltas inverted from the device) the content follows the fingers: right is +x, up is -y; without it both flip.
    public static func fingers(deltaX: CGFloat, deltaY: CGFloat, natural: Bool) -> (right: CGFloat, up: CGFloat) {
        natural ? (deltaX, -deltaY) : (-deltaX, deltaY)
    }
}
