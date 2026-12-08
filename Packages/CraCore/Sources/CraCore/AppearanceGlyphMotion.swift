import Foundation

/// How the theme editor's chosen appearance glyph moves on its own, as in Arc (GitHub #1220). Measured on a 60 fps
/// recording of Arc 1.175's theme editor (manonstreet's, 8 Dec 2026): while Auto is chosen its three sparkles shrink and
/// spring back one after another, while Dark is chosen the moon's two stars do (the moon stays), and while Light is
/// chosen the sun turns. Every 1.5 s, the same each time. Nothing moves with Reduce Motion, nor on a glyph not chosen.
public enum AppearanceGlyphMotion {
    /// One star of a glyph: where it sits in the symbol (its four tips, as fractions of the symbol's width and height
    /// from the top left) and how it twinkles.
    public struct Star: Equatable, Sendable {
        public let centreX: Double, centreY: Double
        /// From the centre to the side tips and to the top and bottom tips.
        public let halfWidth: Double, halfHeight: Double
        /// Seconds into each cycle when it starts to shrink.
        public let start: Double
        /// How small it gets.
        public let smallest: Double
    }

    /// The twinkle repeats every 1.5 s (Arc: each star shrank at 0.45, 1.95 … s on the recording).
    public static let period = 1.5
    /// The first star starts shrinking this long after the glyph is chosen (Arc's moon: 0.08 s after the click).
    public static let firstStart = 0.08
    /// A star shrinks for 0.25 s, stays small 0.05 s and comes back in 0.4 s, a little past its size before it settles.
    public static let shrink = 0.25, hold = 0.05, grow = 0.4
    /// How far past full size the spring goes: Arc's stars reach about 3 % over.
    public static let overshoot = 1.2

    /// The sun's rays turn clockwise at 45° a second (one of its eight rays to the next each second): Arc's sun
    /// turned 44–45° a second, steadily.
    public static let sunDegreesPerSecond = 45.0

    /// The stars of `appearance`'s glyph, in the order they twinkle. Auto is Arc's sparkles: the big star at the lower
    /// left first, then the one to its upper right, then the small one at the top. macOS 26's "sparkles" symbol is
    /// their mirror image (big star at the lower right), so Cra draws it flipped (`mirrored`) and these are measured on
    /// the flipped symbol. Dark is "moon.stars.fill": the star at the right first, then the small one at the top.
    public static func stars(_ appearance: String) -> [Star] {
        switch appearance {
        case "auto":
            [Star(centreX: 0.434, centreY: 0.639, halfWidth: 0.372, halfHeight: 0.308, start: 0, smallest: 0.55),
             Star(centreX: 0.756, centreY: 0.366, halfWidth: 0.182, halfHeight: 0.154, start: 0.16, smallest: 0.45),
             Star(centreX: 0.531, centreY: 0.152, halfWidth: 0.116, halfHeight: 0.096, start: 0.33, smallest: 0.45)]
        case "dark":
            [Star(centreX: 0.830, centreY: 0.385, halfWidth: 0.170, halfHeight: 0.161, start: 0, smallest: 0.2),
             Star(centreX: 0.622, centreY: 0.161, halfWidth: 0.108, halfHeight: 0.102, start: 0.15, smallest: 0.05)]
        default: []
        }
    }

    /// Whether Cra draws `appearance`'s symbol flipped left to right to look like Arc's (Auto's sparkles).
    public static func mirrored(_ appearance: String) -> Bool { appearance == "auto" }

    /// `star`'s scale `t` seconds after its glyph was chosen.
    public static func scale(_ star: Star, at t: Double) -> Double {
        guard t >= firstStart else { return 1 }
        let tau = (t - firstStart).truncatingRemainder(dividingBy: period) - star.start
        guard tau > 0 else { return 1 }
        if tau < shrink { return 1 - (1 - star.smallest) * easeInOut(tau / shrink) }
        if tau < shrink + hold { return star.smallest }
        let u = (tau - shrink - hold) / grow
        guard u < 1 else { return 1 }
        return star.smallest + (1 - star.smallest) * easeOutBack(u)
    }

    /// The sun's turn in degrees, clockwise, `t` seconds after it was chosen.
    public static func sunAngle(at t: Double) -> Double {
        (max(0, t) * sunDegreesPerSecond).truncatingRemainder(dividingBy: 360)
    }

    private static func easeInOut(_ x: Double) -> Double { x * x * (3 - 2 * x) }

    /// Rises past 1 and settles on it at 1.
    private static func easeOutBack(_ x: Double) -> Double {
        let c = overshoot, y = x - 1
        return 1 + (c + 1) * y * y * y + c * y * y
    }
}
