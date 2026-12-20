import Foundation

/// How the sidebar hides and comes back on ⌘S. Arc 1.172.1 does it in 85 ms on (0.3, 0.7, 0.5, 1) (Victor's Arc,
/// 8 Nov 2026, `screencapture -V` at 60 fps: 42–44 / 71–73 / 89 / 97–98 % after frames 1–4). Cra matched that until
/// it showed as a stutter: 5 frames at 60 Hz with 42 % of the travel in the first, and at 120 Hz 22 % a frame, so a
/// single late frame (the page relays out every frame) read as a dropped one. Now 260 ms on the ease-out macOS uses
/// for panels, so no frame moves more than about a quarter of the way at 60 Hz or an eighth at 120 Hz.
public enum SidebarMotion {
    public static let duration: TimeInterval = 0.26
    /// The cubic Bézier's control points (CAMediaTimingFunction).
    public static let curve: (Double, Double, Double, Double) = (0.32, 0.72, 0, 1)

    /// The share of the travel done `t` seconds in.
    public static func progress(at t: TimeInterval, curve c: (Double, Double, Double, Double) = curve, duration: TimeInterval = duration) -> Double {
        let x = min(1, max(0, t / duration))
        var lo = 0.0, hi = 1.0
        for _ in 0..<50 {
            let s = (lo + hi) / 2
            let bx = 3 * (1 - s) * (1 - s) * s * c.0 + 3 * (1 - s) * s * s * c.2 + s * s * s
            if bx < x { lo = s } else { hi = s }
        }
        let s = (lo + hi) / 2
        return 3 * (1 - s) * (1 - s) * s * c.1 + 3 * (1 - s) * s * s * c.3 + s * s * s
    }

    /// One ⌘S slide's frame-by-frame progress, timed from its first drawn frame (`SettleClock`, #1957).
    /// A delay before the display link's first tick used to eat most or all of the curve so Frame 1
    /// jumped straight to 70–100 %. Anchoring to the first frame starts every slide at most one display
    /// interval in (about 8 % at 120 Hz, 16 % at 60 Hz) so the whole curve plays smoothly.
    public struct Slide: Sendable, Equatable {
        public private(set) var clock: SettleClock
        public let duration: TimeInterval

        public init(started: TimeInterval, duration: TimeInterval = SidebarMotion.duration) {
            self.clock = SettleClock(started: started)
            self.duration = duration
        }

        /// Progress in `[0, 1)` for a display-link frame at `frame` (`targetTimestamp`) with refresh
        /// `interval`, or `nil` once the slide has reached its end.
        public mutating func progress(atFrame frame: TimeInterval, interval: TimeInterval) -> Double? {
            guard duration > 0 else { return nil }
            let t = clock.elapsed(atFrame: frame, interval: interval)
            guard t < duration else { return nil }
            return SidebarMotion.progress(at: t, duration: duration)
        }
    }
}
