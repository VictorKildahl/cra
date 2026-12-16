import CoreGraphics

/// Interface size (Ideas #1754; Cra's own, not in Arc): Cra's own chrome drawn larger or smaller, 85 % to 125 % in
/// steps of 5, Arc's 100 % by default, for large high-resolution screens where Arc's sizes look small (#1152). Not
/// web pages (page zoom stays Chromium's), the traffic lights or their centre line, the window's corners, hairlines,
/// the Settings window, onboarding, or the system's popovers and menus.
///
/// Every length is Arc's in points times the size, rounded once to a whole point (`scaled`). A whole point is a whole
/// pixel at 1x and at 2x, so nothing lands between pixels, and at 100 % every length is Arc's exactly. A length made of
/// parts, such as a row of favorites (its tiles and the gaps between them), is added up from its scaled parts and never
/// scaled on its own, so the parts always fit: rounded apart from its tiles and gaps, a row can come out shorter than
/// they are, and its last tile wraps.
///
/// A corner is scaled the same way, in one step with any other share of Arc's (radius = Arc's × share × size, rounded
/// once), so a corner never picks up two roundings.
public struct InterfaceSize: Equatable, Hashable, Sendable {
    /// Arc's own sizes.
    public static let arc = InterfaceSize(1)
    /// What the setting offers: 85 % to 125 % (not up to 150 %: there Arc's narrowest sidebar can't hold a row).
    public static let range: ClosedRange<Double> = 0.85...1.25
    public static let step: Double = 0.05

    /// The size in whole percent, 85 to 125 on a step of 5, so two sizes compare exactly and `scaled` multiplies by a
    /// whole number.
    public let percent: Int
    /// The size as a share of Arc's, 0.85 to 1.25.
    public var value: Double { Double(percent) / 100 }

    /// `value` as it draws (`clamped`).
    public init(_ value: Double) {
        percent = Self.percent(value)
    }

    /// A stored size as Cra draws it: the nearest step within `range`; anything unreadable is Arc's.
    public static func clamped(_ value: Double) -> Double { Double(percent(value)) / 100 }

    private static func percent(_ value: Double) -> Int {
        guard value.isFinite else { return 100 }
        let held = min(range.upperBound, max(range.lowerBound, value))
        return Int((held / step).rounded()) * Int((step * 100).rounded())
    }

    /// `arcPoints`, a length Arc draws, at this size: rounded once to a whole point. At 100 % it is Arc's.
    public func scaled(_ arcPoints: CGFloat) -> CGFloat {
        (arcPoints * CGFloat(percent) / 100).rounded()
    }
}

/// One rounding to the screen's pixels for every view: `value` on the nearest whole pixel at `scale` (the backing
/// scale, 1 or 2), so a glyph or a hairline stays sharp at 1x as well as at 2x (docs/reviewing.md, "Pixel-aligned at
/// 1x"). The views that still round on their own (`px()` in FolderGlyphView and others) move to it as they are touched.
public enum PixelSnap {
    public static func snap(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        guard scale > 0, scale.isFinite else { return value.rounded() }
        return (value * scale).rounded() / scale
    }
}
