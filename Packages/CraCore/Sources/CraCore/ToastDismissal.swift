import CoreGraphics
import Foundation

/// Settings ▸ Tabs & Links ▸ Behavior ▸ "How long toasts stay", not in Arc: Arc's stay 4.85 s (1.171, 2 Nov 2026).
/// A toast that waits for its ✕ has no time.
public enum ToastDuration: String, Codable, CaseIterable, Identifiable, Sendable {
    case quarterSecond, halfSecond, oneSecond, twoSeconds, threeSeconds, arc

    public var id: String { rawValue }

    public var seconds: TimeInterval {
        switch self {
        case .quarterSecond: 0.25
        case .halfSecond: 0.5
        case .oneSecond: 1
        case .twoSeconds: 2
        case .threeSeconds: 3
        case .arc: 4.85
        }
    }

    /// A toast that offers a second press ("⎋ again to exit fullscreen") takes it only while it shows, so it stays long
    /// enough to read and press: with less, a page that locks the keyboard couldn't be left with Esc.
    public var offerSeconds: TimeInterval { max(seconds, 2) }

    public var label: String {
        switch self {
        case .quarterSecond: "0.25 seconds"
        case .halfSecond: "0.5 seconds"
        case .oneSecond: "1 second"
        case .twoSeconds: "2 seconds"
        case .threeSeconds: "3 seconds"
        case .arc: "5 seconds"
        }
    }
}

/// Two fingers swiped up on a toast, or a drag up with the button held, send it away before its time (not in Arc).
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
