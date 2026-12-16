import CoreGraphics
import Foundation

/// Settings ▸ Design ▸ Sidebar ▸ Corners (Cra's own, not in Arc, Ideas #1755): how round Cra's own shapes are, as a
/// share of Arc's corners. Arc's corners aren't one number but a family measured from Arc (a row's 10 pt at 40, a tab's
/// fill's 12, a favorite tile's 12, the page card's 6), so one slider scales them all together rather than setting a
/// single radius that would leave the rest behind. 100 % is Arc's, and every corner is then exactly what it was; 0 is
/// square; 200 % rounds a tab's fill into a capsule. Shapes inside another stay concentric with it (`concentric`).
///
/// The window's own corners, the traffic lights, menus and popovers are the system's and keep their shape.
public struct CornerRoundness: Equatable, Sendable {
    /// Arc's corners, in percent.
    public static let arcPercent: Double = 100
    public static let arc = CornerRoundness(percent: arcPercent)
    /// What the slider offers, in whole percent: square to twice Arc's.
    public static let percentRange: ClosedRange<Double> = 0...200
    /// One notch: 21 ticks, near Settings' other sliders.
    public static let percentStep: Double = 10

    /// The share of Arc's corners, 0 to 2.
    public let factor: CGFloat

    public init(percent: Double = CornerRoundness.arcPercent) {
        factor = CGFloat(Self.clampedPercent(percent) / 100)
    }

    /// A stored roundness as Cra draws it: whole steps within `percentRange`; anything unreadable is Arc's.
    public static func clampedPercent(_ percent: Double) -> Double {
        guard percent.isFinite else { return arcPercent }
        let stepped = (percent / percentStep).rounded() * percentStep
        return min(percentRange.upperBound, max(percentRange.lowerBound, stepped))
    }

    public var isArc: Bool { factor == 1 }

    /// A corner Arc draws `arc` points round, on a shape whose shorter side is `side`: in whole points, so it lands on
    /// whole pixels at 1x, and never more than half the side, where the shape is already a capsule. At Arc's
    /// roundness an Arc corner comes back as it was, rounded as before.
    /// `size` (Interface size, Ideas #1754) multiplies it in the same step, so a corner is rounded once, not twice.
    public func radius(arc: CGFloat, side: CGFloat = .greatestFiniteMagnitude, size: InterfaceSize = .arc) -> CGFloat {
        min((arc * factor * CGFloat(size.percent) / 100).rounded(), (max(0, side) / 2).rounded(.down))
    }

    /// The corner of a shape `inset` points inside one whose corner is `outer`, so their curves stay parallel (a
    /// close button in a row, a card inside a card).
    public static func concentric(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(0, outer - inset)
    }
}
