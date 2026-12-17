import CoreGraphics
import Foundation

/// The springs the home page moves on, as SwiftUI's `spring(response:dampingFraction:)` (PeekControlLook.Spring turns
/// one into Core Animation's stiffness and damping).
public enum HomeMotion {
    public typealias Spring = PeekControlLook.Spring
    /// Most movement: the mark rising, panels, the list growing.
    public static let smooth = Spring(response: 0.4, dampingFraction: 0.85)
    /// Small, quick changes: a hover, a button coming alive.
    public static let snappy = Spring(response: 0.2, dampingFraction: 0.9)
    /// A little overshoot: tiles landing, a pill popping in.
    public static let bouncy = Spring(response: 0.3, dampingFraction: 0.6)
    /// A press going down.
    public static let press = Spring(response: 0.12, dampingFraction: 1)
    /// A press coming back up.
    public static let release = Spring(response: 0.28, dampingFraction: 0.55)
    /// How long apart tiles start when a row or grid comes in one after another.
    public static let stagger: Double = 0.035
    /// A pressed tile or button's scale.
    public static let pressScale: CGFloat = 0.94

    /// A value moving on a spring, stepped a frame at a time (the page's heights and widths, which lay out their
    /// contents as they change).
    public struct Value: Equatable, Sendable {
        public var value: Double
        public var velocity: Double = 0
        public var target: Double

        public init(_ value: Double) {
            self.value = value
            target = value
        }

        /// `dt` seconds on along `s`: the damped oscillator's own solution, so a long frame can't make it run away.
        public mutating func advance(by dt: Double, on s: Spring) {
            guard dt > 0 else { return }
            let w0 = 2 * Double.pi / s.response
            let z = min(max(s.dampingFraction, 0), 1)
            let x0 = value - target
            let v0 = velocity
            if z < 1 {
                let wd = w0 * (1 - z * z).squareRoot()
                let b = (v0 + z * w0 * x0) / wd
                let e = exp(-z * w0 * dt), c = cos(wd * dt), sn = sin(wd * dt)
                value = target + e * (x0 * c + b * sn)
                velocity = e * ((b * wd - z * w0 * x0) * c - (x0 * wd + z * w0 * b) * sn)
            } else {
                // Critically damped.
                let b = v0 + w0 * x0
                let e = exp(-w0 * dt)
                value = target + (x0 + b * dt) * e
                velocity = (b - w0 * (x0 + b * dt)) * e
            }
        }

        /// Close enough to `target`, and slow enough, to stop drawing: within a hundredth of a point.
        public var isSettled: Bool { abs(value - target) < 0.01 && abs(velocity) < 0.5 }

        /// Jump to the target (Reduce Motion, or nothing on screen yet).
        public mutating func snap() {
            value = target
            velocity = 0
        }
    }

    /// How long a spring takes to settle within `epsilon` of its target, for CASpringAnimation's duration.
    public static func settle(_ s: Spring, epsilon: Double = 0.001) -> Double {
        let w0 = 2 * Double.pi / s.response
        let z = min(max(s.dampingFraction, 0.05), 1)
        return min(3, -log(epsilon) / (z * w0))
    }
}

/// Rise's geometry: the bar's width steps with the card, the bar's top sits above the middle, the mark peeks out
/// above the bar.
public enum RiseLayout {
    /// The room under the field row's divider, above the suggestions or, at rest, the buttons: twice the command bar's 6,
    /// which reads better on the larger home card (ikoshura, #1851).
    public static let dividerGap: CGFloat = 12
    /// Half a point of rim, the 60 pt field row, `dividerGap`, the 32 pt buttons (Cra's DialogButton), `dividerGap` again
    /// and the other half point.
    public static let barHeight: CGFloat = 117
    /// 12 pt, as Cra's other panels over a page have them (the floating sidebar, popovers, menus, the tab hover card), not
    /// 20 (ikoshura's tighter corners, Discord #ideas 12 Dec 2026, in Cra's own measures).
    public static let barRadius: CGFloat = 12
    /// The bar's buttons (the chip, the mic, Go): 8 pt, as rows and buttons inside Cra's 12 pt panels have them.
    public static let buttonRadius: CGFloat = 8
    public static let markSize: CGFloat = 100
    /// How much of the mark shows above the bar (its bottom is clipped by the bar).
    public static let markAboveBar: CGFloat = 84
    /// The top segment drifts this far sideways as it rises.
    public static let drift: CGFloat = 6

    public static func barWidth(cardWidth w: CGFloat) -> CGFloat {
        let content: CGFloat = w < 708 ? (w <= 636 ? w - 20 : 616) : w < 1700 ? 652 : 774
        return max(0, min(content, w - 28))
    }

    /// The bar's top in a card `height` tall (top-left origin): 158 pt above the middle, never above 100 pt, then 38 pt
    /// lower and a point more.
    public static func barTop(cardHeight h: CGFloat) -> CGFloat {
        max(h / 2 - 158, 100) + 38 + 1
    }

    public static func barFrame(cardWidth w: CGFloat, cardHeight h: CGFloat) -> CGRect {
        let bw = barWidth(cardWidth: w)
        return CGRect(x: max(w / 2 - bw / 2, 14) + 1, y: barTop(cardHeight: h), width: bw, height: barHeight)
    }

    /// The sites visited most: small cards in one row under the bar, as many as fit.
    public static let siteSize = CGSize(width: 84, height: 86)
    public static let siteGap: CGFloat = 8
    /// From the bar's resting bottom to the row's top.
    public static let barToSites: CGFloat = 34
    /// When the first site card sets off (seconds from the light's first frame), just after the mark's top segment
    /// (HomeMark.delays); the others follow HomeMotion.stagger apart.
    public static let sitesDelay: Double = 0.3
    /// The row is never wider than eight cards, nor closer than 24 pt to the card's sides.
    public static let sitesMaxWidth: CGFloat = 728

    /// The site cards' frames in a card `w`×`h` (top-left origin): one row centred under the bar's resting frame, up to
    /// FrequentSites.limit and as many as fit across; none when the row wouldn't fit under the bar with 16 pt to spare.
    public static func siteFrames(cardWidth w: CGFloat, cardHeight h: CGFloat, count: Int) -> [CGRect] {
        let bar = barFrame(cardWidth: w, cardHeight: h)
        let top = bar.maxY + barToSites
        guard count > 0, top + siteSize.height + 16 <= h else { return [] }
        let across = min(w - 48, sitesMaxWidth)
        let fit = max(0, Int(((across + siteGap) / (siteSize.width + siteGap)).rounded(.down)))
        let n = min(count, fit, FrequentSites.limit)
        let rowW = CGFloat(n) * siteSize.width + CGFloat(max(0, n - 1)) * siteGap
        let x0 = ((w - rowW) / 2).rounded()
        return (0..<n).map { CGRect(x: x0 + CGFloat($0) * (siteSize.width + siteGap), y: top, width: siteSize.width, height: siteSize.height) }
    }
}

/// The Cra mark (brand/cra-segments.svg) as the home page draws it: four arcs, one per segment.
public enum HomeMark {
    /// The segments' ends on the 64 pt canvas (y down), as the SVG gives them: yellow, green, red, blue. Each is an arc
    /// of radius 18, the short way, sweep 0 (anticlockwise on screen).
    public static let segments: [(from: CGPoint, to: CGPoint)] = [
        (CGPoint(x: 23, y: 47.59), CGPoint(x: 43.08, y: 46.18)),
        (CGPoint(x: 14.04, y: 30.74), CGPoint(x: 24.68, y: 48.44)),
        (CGPoint(x: 25.26, y: 15.31), CGPoint(x: 14.01, y: 32.63)),
        (CGPoint(x: 43.08, y: 17.82), CGPoint(x: 23.55, y: 16.11)),
    ]
    public static let radius: CGFloat = 18
    /// The stroke's width on the canvas.
    public static let stroke: CGFloat = 12
    /// The white border's width on the canvas: a wider white stroke under each segment, as the brand file draws it.
    public static let border: CGFloat = 19

    /// When each segment sets off (seconds): the bottom two together, then the left, then the top, which drifts in
    /// sideways (RiseLayout.drift). The top ones are drawn behind, so each rises from behind the ones under it.
    public static let delays: [Double] = [0.08, 0.08, 0.17, 0.25]
    public static let drifts: [Bool] = [false, false, false, true]

    /// How far below its place a segment starts: its height over the bar and 2 pt more, so it shows the moment it
    /// sets off and comes up in one even movement.
    public static func hidden(topAboveBar: CGFloat) -> CGFloat { max(0, topAboveBar) + 2 }

    /// The highest point of segment `i`'s stroke on the canvas (y down).
    public static func top(of i: Int) -> CGFloat {
        let seg = segments[i]
        let c = center(from: seg.from, to: seg.to)
        let a0 = atan2(seg.from.y - c.y, seg.from.x - c.x)
        var turn = atan2(seg.to.y - c.y, seg.to.x - c.x) - a0
        // Sweep 0 on a y-down canvas: the angle grows less.
        while turn > 0 { turn -= 2 * .pi }
        while turn <= -2 * .pi { turn += 2 * .pi }
        var top = CGFloat.infinity
        for k in 0...96 {
            let a = a0 + turn * CGFloat(k) / 96
            top = min(top, c.y + radius * sin(a))
        }
        return top - stroke / 2
    }

    /// The centre of the SVG arc from `a` to `b` (y down, small arc, sweep 0). The four segments don't share one: each
    /// ends where its own circle puts it, and drawing them about a common centre bends their ends.
    public static func center(from a: CGPoint, to b: CGPoint, radius r: CGFloat = radius) -> CGPoint {
        // SVG implementation notes F.6.5, no rotation: large-arc = sweep, so the root's sign is negative.
        let x1 = (a.x - b.x) / 2, y1 = (a.y - b.y) / 2
        let d2 = x1 * x1 + y1 * y1
        guard d2 > 0 else { return a }
        let k = -sqrt(max(0, r * r - d2) / d2)
        return CGPoint(x: k * y1 + (a.x + b.x) / 2, y: -k * x1 + (a.y + b.y) / 2)
    }
}

extension HomeMark {
    /// How wide the mark is drawn (points): Large, Victor's pick of four sizes (10 Dec 2026). It comes in with the spin
    /// (its segments swing round the circle's centre into place), in tones of the space's colour, with no white border.
    public static let width: CGFloat = 96
    /// The room between the mark's 64-unit box and the bar's top: 8 pt, then 14 (Victor, 10 Dec 2026: "a tiny bit more
    /// space between the C logo and the input field").
    public static let gapToBar: CGFloat = 14

    /// The space's colour as the page's light, the mark and the selected row take it (hue, saturation, brightness,
    /// 0...1, from sRGB): pushed to 0.35–0.75 saturation and at least 0.68 brightness, so a navy or muted space still
    /// reads as a colour. A grey, black or white space has no hue to push (macOS reports red), so the push fades in over
    /// the first 0.06 of the colour's chroma: a black space keeps a grey mark and a white light (Victor, 10 Dec 2026, a
    /// pink C on #1A1A1A).
    public static func vivid(red: Double, green: Double, blue: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        let hi = max(red, green, blue), lo = min(red, green, blue), chroma = hi - lo
        var hue = 0.0
        if chroma > 0 {
            if hi == red { hue = (green - blue) / chroma } else if hi == green { hue = (blue - red) / chroma + 2 } else { hue = (red - green) / chroma + 4 }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let saturation = hi > 0 ? chroma / hi : 0
        let pushed = min(0.75, max(0.35, saturation)) * min(1, chroma / neutralChroma)
        return (hue, pushed, max(0.68, hi))
    }
    /// How much chroma (the channels' spread) a colour needs before the push to a vivid colour is whole.
    public static let neutralChroma = 0.06

    /// The four segments in one colour (hue, saturation, brightness, 0...1), in `segments` order: the foot of the C
    /// deepest and most saturated, its top lightest, as one shape lit from above.
    public static func tones(hue: Double, saturation: Double, brightness: Double) -> [(hue: Double, saturation: Double, brightness: Double)] {
        segments.indices.map { i in
            let t = Double(i) / Double(segments.count - 1)
            // Brightness runs from three quarters of the colour's toward white, so a bright colour still lightens upward.
            let deep = brightness * 0.75
            return (hue, min(1, max(0, saturation * (1.1 - 0.55 * t))), min(1, max(0, deep + (1 - deep) * 0.8 * t)))
        }
    }
}
