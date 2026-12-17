import Foundation

/// How long the sidebar's hover fills fade, and on which curve, fitted to Arc 1.177 at 120 Hz (PR #1694).
public enum SidebarHoverTiming {
    /// The URL field, the sidebar's buttons and the favorites.
    public static let control: Double = 0.15

    /// A tab row’s buttons, measured on Arc 1.177 at 1x and 2x.
    public static let tabRowButton: Double = 0.1

    /// The Space dock's fill and icon. Arc 1.177 (Risengan, eight pointer entries and exits on an inactive Space at
    /// 2x and 120 Hz, PR #1694): 10 to 90 % of the fade in about 140 ms either way, settled about 200 ms after the
    /// pointer left and 235 ms after it came.
    public static let spaceDock: Double = 0.25

    /// The Space dock's curve: Core Animation's default ease, as cubic Bézier control points.
    public static let spaceDockCurve: (x1: Double, y1: Double, x2: Double, y2: Double) = (0.25, 0.1, 0.25, 1)

    /// The fraction of the fade's duration at which a cubic Bézier timing curve reaches `progress` (0...1).
    public static func time(reaching progress: Double, curve c: (x1: Double, y1: Double, x2: Double, y2: Double)) -> Double {
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double { 3 * a * t * (1 - t) * (1 - t) + 3 * b * t * t * (1 - t) + t * t * t }
        var lo = 0.0, hi = 1.0
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if bezier(mid, c.y1, c.y2) < progress { lo = mid } else { hi = mid }
        }
        return bezier(lo, c.x1, c.x2)
    }
}
