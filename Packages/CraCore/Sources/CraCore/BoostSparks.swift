import CoreGraphics
import Foundation

/// Arc's site controls button while a Boost is on for the page (GitHub #1769, @giladgd's two recordings of Arc at 1x):
/// the squircle is filled, its sliders cut out of the fill, and three four-pointed sparks twinkle round its corners,
/// top left, then bottom right, then top right. The burst starts as the button comes out over the address field and
/// comes back every 4.08 s while it stays out. Measured on the recordings sampled at 50 frames a second: the sparks
/// start 0.24, 0.46 and 0.66 s after the button shows, each grows and shrinks in 0.76 to 0.82 s, and they start again
/// 4.08 s later (1.0, 5.16, 9.08, 13.24 s in the first). Points are in SiteControlsGlyph's 18 pt box, y down.
public enum BoostSparks {
    public struct Spark: Equatable, Sendable {
        /// The spark's middle in the glyph's box.
        public let x: Double
        public let y: Double
        /// Its points' reach from the middle, fully grown.
        public let radius: Double
        /// Seconds after the button shows, and how long it lives.
        public let start: Double
        public let life: Double
    }

    public static let period = 4.08

    public static let sparks: [Spark] = [
        Spark(x: -1.5, y: 1.0, radius: 2.2, start: 0.24, life: 0.76),
        Spark(x: 19.5, y: 19.0, radius: 2.6, start: 0.46, life: 0.76),
        Spark(x: 18.5, y: 0.0, radius: 2.2, start: 0.66, life: 0.82),
    ]

    /// Whether the page's button is Arc's boosted one: a Boost of the user's own is on for its site. Cra's built-in
    /// Boosts (BuiltInBoosts), which Arc never had, don't light it.
    public static func lit(url: String, boosts: [Boost], isBuiltIn: (UUID) -> Bool) -> Bool {
        Boost.applying(to: url, from: boosts).contains { !isBuiltIn($0.id) }
    }

    /// How grown each spark is (0 to 1) `t` seconds after the button showed: a sine's hump over its life, again every
    /// period.
    public static func scales(at t: Double) -> [Double] {
        guard t >= 0 else { return sparks.map { _ in 0 } }
        let inCycle = t.truncatingRemainder(dividingBy: period)
        return sparks.map { s in
            let p = (inCycle - s.start) / s.life
            return p > 0 && p < 1 ? sin(.pi * p) : 0
        }
    }

    /// One spark, grown to `radius` round (0, 0): four points whose sides curve in, as Arc's.
    public static func star(radius: Double) -> CGPath {
        let path = CGMutablePath()
        let pinch = radius * 0.18
        let points = [CGPoint(x: 0, y: -radius), CGPoint(x: radius, y: 0), CGPoint(x: 0, y: radius), CGPoint(x: -radius, y: 0)]
        path.move(to: points[0])
        for i in 0..<4 {
            let next = points[(i + 1) % 4]
            let mid = CGPoint(x: (points[i].x + next.x) / 2, y: (points[i].y + next.y) / 2)
            let control = CGPoint(x: mid.x * pinch / max(radius / 2, .ulpOfOne), y: mid.y * pinch / max(radius / 2, .ulpOfOne))
            path.addQuadCurve(to: next, control: control)
        }
        path.closeSubpath()
        return path
    }
}
