import CoreGraphics
import Foundation

/// The face on the second big key of Settings ▸ Shortcuts, which comes alive as the tab opens (#2156, giladgd's
/// recordings of Arc 1.178 measured frame by frame, Dec 2026): after a second it blinks and tilts its head one way, blinks
/// again and tilts it the other way, winks and settles. Arc plays it the first two times the tab shows and then no more
/// until Settings is closed. Sizes are points from the middle of the key's cap, y down.
public enum ShortcutsSmiley {
    // The face at rest: two eyes standing on their feet, and a mouth.
    public static let stroke: CGFloat = 4
    public static let eyeX: CGFloat = 5.25
    public static let eyeFoot: CGFloat = 2
    public static let eyeHeight: CGFloat = 12.5
    public static let mouthX: CGFloat = 10
    public static let mouthY: CGFloat = 8.9
    /// How far down the mouth's curve is pulled.
    public static let mouthPull: CGFloat = 15.5
    /// The point the head turns about.
    public static let neck: CGFloat = 3.4

    /// The head's tilt (degrees, clockwise), where it has moved to, and how open each eye is (1 open, 0 a dot).
    public struct Pose: Equatable, Sendable {
        public var tilt: CGFloat
        public var x: CGFloat
        public var y: CGFloat
        public var left: CGFloat
        public var right: CGFloat
        public init(tilt: CGFloat = 0, x: CGFloat = 0, y: CGFloat = 0, left: CGFloat = 1, right: CGFloat = 1) {
            (self.tilt, self.x, self.y, self.left, self.right) = (tilt, x, y, left, right)
        }
        public static let rest = Pose()
    }

    /// When the face is still again.
    public static let duration: TimeInterval = 4

    /// Seconds after the tab opened, and the pose there.
    private static let head: [(TimeInterval, tilt: CGFloat, x: CGFloat, y: CGFloat)] = [
        (0.91, 0, 0, 0), (0.99, 1.6, 0, 0.5), (1.06, 2.4, -0.35, 1.5), (1.11, 2.8, -0.8, 0.6), (1.16, 3.2, -0.9, -0.4),
        (1.20, 3.2, -1.15, -1.1), (1.28, 3.4, -1.4, -2), (1.55, 4.7, -1.4, -2), (1.72, 5, -1.4, -1.9), (1.82, 4.2, -1.2, -1.5),
        (1.87, 3.3, -0.9, -1.2), (1.93, 1.8, -0.3, -0.6), (2, 0.7, 0.75, 0), (2.07, -0.7, 1.75, -0.7), (2.14, -2.2, 2.35, -1.1),
        (2.22, -3.5, 2.6, -1.4), (2.34, -4.9, 2.6, -1.8), (2.6, -5.4, 2.45, -2.4), (2.78, -5, 2.5, -2.5), (2.86, -3.5, 2.8, -1.9),
        (2.89, -2.2, 2.9, -1.4), (2.93, 0.4, 3, -1), (2.97, 5.8, 3.4, -0.6), (3, 9.7, 3.5, -0.2), (3.05, 10.7, 2.95, 0),
        (3.08, 10.2, 2.5, 0), (3.11, 8.3, 1.95, 0), (3.17, 5.1, 1.1, 0), (3.20, 3.4, 0.7, 0), (3.24, 0.9, 0.35, 0), (3.28, 0, 0.15, 0),
        (3.37, -1.8, 0, 0), (3.42, -1.8, 0, 0), (3.5, -1.2, 0, 0), (3.62, -0.6, 0, 0), (4, 0, 0, 0),
    ]
    private static let blinks: [(TimeInterval, left: CGFloat, right: CGFloat)] = [
        (0.91, 1, 1), (0.95, 0.75, 0.75), (0.985, 0, 0), (1.025, 0, 0), (1.065, 0.35, 0.35), (1.11, 0.75, 0.75), (1.16, 1, 1),
        (1.87, 1, 1), (1.89, 0.55, 0.55), (1.92, 0, 0), (1.95, 0, 0), (2, 0.45, 0.45), (2.04, 0.8, 0.8), (2.1, 1, 1),
        (2.86, 1, 1), (2.89, 1, 0.8), (2.93, 1, 0.25), (2.96, 1, 0), (2.99, 1, 0), (3.05, 1, 0.35), (3.11, 1, 0.85), (3.17, 1, 1),
    ]

    /// The face `time` seconds after the tab opened.
    public static func pose(at time: TimeInterval) -> Pose {
        guard time > 0, time < duration else { return .rest }
        var pose = Pose.rest
        let (a, b, f) = span(head.map(\.0), time)
        pose.tilt = mix(head[a].tilt, head[b].tilt, f)
        pose.x = mix(head[a].x, head[b].x, f)
        pose.y = mix(head[a].y, head[b].y, f)
        let (c, d, g) = span(blinks.map(\.0), time)
        pose.left = mix(blinks[c].left, blinks[d].left, g)
        pose.right = mix(blinks[c].right, blinks[d].right, g)
        return pose
    }

    /// The keyframes around `time` and how far it is between them.
    private static func span(_ times: [TimeInterval], _ time: TimeInterval) -> (Int, Int, CGFloat) {
        guard let next = times.firstIndex(where: { $0 > time }) else { return (times.count - 1, times.count - 1, 0) }
        guard next > 0 else { return (0, 0, 0) }
        return (next - 1, next, CGFloat((time - times[next - 1]) / (times[next] - times[next - 1])))
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ f: CGFloat) -> CGFloat { a + (b - a) * f }

    /// The lines to stroke, round-capped and `stroke` wide: each eye from its foot to its top, and the mouth.
    public static func lines(_ pose: Pose, center: CGPoint) -> CGPath {
        let turn = CGAffineTransform(translationX: center.x + pose.x, y: center.y + neck + pose.y)
            .rotated(by: pose.tilt * .pi / 180).translatedBy(x: 0, y: -neck)
        let path = CGMutablePath()
        for (x, open) in [(-eyeX, pose.left), (eyeX, pose.right)] {
            let foot = eyeFoot - stroke / 2
            // A closed eye is a dot: a line with no length draws no cap.
            path.move(to: CGPoint(x: x, y: foot), transform: turn)
            path.addLine(to: CGPoint(x: x, y: foot - max((eyeHeight - stroke) * open, 0.01)), transform: turn)
        }
        path.move(to: CGPoint(x: -mouthX, y: mouthY), transform: turn)
        path.addQuadCurve(to: CGPoint(x: mouthX, y: mouthY), control: CGPoint(x: 0, y: mouthPull), transform: turn)
        return path
    }

    /// How often the tab has shown since Settings opened.
    public struct Visits: Equatable, Sendable {
        private var count = 0
        public init() {}
        /// The tab shows: whether the face plays this time.
        public mutating func plays(reduceMotion: Bool = false) -> Bool {
            guard !reduceMotion else { return false }
            count += 1
            return count <= 2
        }
    }
}
