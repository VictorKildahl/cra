import CoreGraphics
import Foundation

/// Two fingers swiped toward a toast's edge (right, for Cra's toast at the page's top right) or up send it away, as
/// Arc's toast window does (swipeToDismissAtEdge, #1966); a drag up with the button held does the same (#1967).
public struct ToastSwipe: Sendable {
    /// How far the fingers (or the pointer) go before the toast leaves, so resting fingers don't send it away.
    public static let dismissTravel: CGFloat = 16

    private var tracking = false
    private var travelRight: CGFloat = 0
    private var travelUp: CGFloat = 0

    public init() {}

    /// Two fingers started to scroll on the toast, or the button went down on it.
    public mutating func begin() {
        tracking = true
        travelRight = 0
        travelUp = 0
    }

    /// One scroll event's deltas (AppKit's scrollingDeltaX and Y); `inverted` is its `isDirectionInvertedFromDevice`
    /// (natural scrolling), which gives the fingers' own direction back. True once, when the toast should go.
    public mutating func move(dx: CGFloat, dy: CGFloat, inverted: Bool) -> Bool {
        let fingers = Self.fingers(deltaX: dx, deltaY: dy, natural: inverted)
        return move(right: fingers.right, up: fingers.up)
    }

    /// One step of the fingers' or the pointer's travel, + right and + up. True once, when it has gone
    /// `dismissTravel` mostly right or mostly up in this gesture. A scroll that began elsewhere, or its momentum
    /// (after end()), never does; toward the page's middle or down, the toast stays.
    public mutating func move(right: CGFloat, up: CGFloat) -> Bool {
        guard tracking else { return false }
        travelRight += right
        travelUp += up
        let goesUp = travelUp >= Self.dismissTravel && travelUp > abs(travelRight)
        let goesRight = travelRight >= Self.dismissTravel && travelRight > abs(travelUp)
        guard goesUp || goesRight else { return false }
        tracking = false
        return true
    }

    public mutating func end() { tracking = false }

    /// The fingers' travel from a scroll event's deltas. With natural scrolling (the deltas inverted from the device)
    /// the content follows the fingers: right is +x, up is -y; without it both flip.
    public static func fingers(deltaX: CGFloat, deltaY: CGFloat, natural: Bool) -> (right: CGFloat, up: CGFloat) {
        natural ? (deltaX, -deltaY) : (-deltaX, deltaY)
    }
}
