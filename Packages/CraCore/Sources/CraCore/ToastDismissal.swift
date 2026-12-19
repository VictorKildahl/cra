import CoreGraphics
import Foundation

/// A drag up with the button held sends a toast away before its time, as Arc's does; two fingers swiped up do the same.
public struct ToastSwipe: Sendable {
    /// How far up the fingers go before the toast leaves, so resting fingers don't send it away.
    public static let dismissTravel: CGFloat = 16

    private var tracking = false
    private var travelX: CGFloat = 0
    private var travelUp: CGFloat = 0

    public init() {}

    /// Two fingers started to scroll on the toast, or the button went down on it.
    public mutating func begin() {
        tracking = true
        travelX = 0
        travelUp = 0
    }

    /// One scroll or drag event (a drag's `dy` is + up, not `inverted`); `inverted` is its `isDirectionInvertedFromDevice` (natural scrolling), which gives the fingers'
    /// own direction back. True once, when the toast should go. A scroll that began elsewhere, or its momentum, never does.
    public mutating func move(dx: CGFloat, dy: CGFloat, inverted: Bool) -> Bool {
        guard tracking else { return false }
        travelX += dx
        travelUp += inverted ? -dy : dy
        guard travelUp >= Self.dismissTravel, travelUp > abs(travelX) else { return false }
        tracking = false
        return true
    }

    public mutating func end() { tracking = false }
}
