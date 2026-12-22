import CoreGraphics
import Foundation

/// When Cra's pinch helper is in front (#2400).
///
/// macOS sends a trackpad pinch only to the app in front. Cra can't come forward for one over the Picture in Picture
/// window while a browser window is on another Space: macOS would take the user there (#1275). The helper
/// (Sources/CraPinchHelper) has no window on another Space, so it comes forward in Cra's place as two fingers touch the
/// window, passes the pinch on, and gives the front back to the app that had it.
public struct PictureInPicturePinchTurn: Sendable, Equatable {
    /// How long after the last touch or pinch the helper gives the front back: short, as the app the user was in is
    /// without the keyboard until then, but longer than the pause between one pinch and the next.
    public static let linger: TimeInterval = 0.6
    /// An activation takes about 40 ms. One asked for this long ago without landing is asked for again.
    static let patience: TimeInterval = 0.3

    /// The app that had the front.
    public private(set) var lender: Int32?
    private var askedAt: TimeInterval?
    private var lastUse: TimeInterval = 0
    private var changedSpace = false

    public init() {}

    /// Two fingers are on the window. Whether the helper comes forward now; `front` is the app in front.
    public mutating func touched(front: Int32?, helper: Int32, at now: TimeInterval) -> Bool {
        lastUse = now
        guard front != helper else { return false }
        if let askedAt, now - askedAt < Self.patience { return false }
        lender = front
        askedAt = now
        changedSpace = false
        return true
    }

    /// A step of a pinch: the helper stays in front.
    public mutating func pinched(at now: TimeInterval) { lastUse = now }

    /// The user went to another Space meanwhile: bringing the lender forward would take them back.
    public mutating func spaceChanged() { if lender != nil { changedSpace = true } }

    /// The user went to another app, or the front was given back.
    public mutating func leftFront() { self = Self() }

    /// Seconds until the front goes back, 0 when it does now, nil when nothing was lent.
    public func remaining(at now: TimeInterval) -> TimeInterval? {
        lender == nil ? nil : max(0, lastUse + Self.linger - now)
    }

    /// Who gets the front back. `topmost`: the app whose window is the front one on the Space on screen.
    public func heir(topmost: Int32?) -> Int32? { changedSpace ? topmost ?? lender : lender }
}

/// What Cra and its pinch helper tell each other, a line each.
public enum PictureInPicturePinchLine: Sendable, Equatable {
    /// From Cra: two fingers are on the window, at this frame (AppKit screen coordinates).
    case touch(CGRect)
    /// From the helper: a step of a pinch, as `NSEvent` has it, and where the pointer is.
    case magnify(phase: UInt, by: Double, at: CGPoint)

    public var text: String {
        switch self {
        case .touch(let f): "touch \(Double(f.minX)) \(Double(f.minY)) \(Double(f.width)) \(Double(f.height))"
        case .magnify(let phase, let by, let at): "magnify \(phase) \(by) \(Double(at.x)) \(Double(at.y))"
        }
    }

    public init?(_ text: String) {
        let words = text.split(separator: " ")
        let numbers = words.dropFirst().compactMap { Double($0) }.filter(\.isFinite)
        guard words.count == 5, numbers.count == 4 else { return nil }
        switch words[0] {
        case "touch":
            guard numbers[2] > 0, numbers[3] > 0 else { return nil }
            self = .touch(CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]))
        case "magnify":
            guard let phase = UInt(words[1]) else { return nil }
            self = .magnify(phase: phase, by: numbers[1], at: CGPoint(x: numbers[2], y: numbers[3]))
        default:
            return nil
        }
    }
}
