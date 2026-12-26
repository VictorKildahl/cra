import Foundation

/// How Arc draws a space's gradient across the window (GitHub #669, measured in Arc 1.174; see
/// docs/arc-reverse-engineering.md "The empty card and the gradient's direction"). The colours blend in
/// Oklab, not sRGB: a red to teal theme stays warm for longer and turns faster near the teal. Fitted to
/// Arc's capture, Oklab is off by 1.2/255 rms and an sRGB ramp by 3.0.
public enum SpaceGradient {
    /// Arc's axis: 45° down to the right from the window's top left corner, whatever the window's
    /// shape, reaching the last colour 0.76 of the way to the far corner and flat from there. Measured
    /// on a 1728×1084, two 927×1069 and a 927×531 window: the angle 45–46° on each (the end 0.76,
    /// 0.76, 0.76 and 0.73 of the way), so it is neither the window's diagonal nor fixed in points.
    public static let angle = 45.0
    public static let reach = 0.76

    /// Start and end of the gradient in a `width`×`height` frame, in points from its top left.
    public static func axis(width: Double, height: Double) -> (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        // Along 45°, the far corner is (w + h)/√2 away; the end point is `reach` of that along the axis.
        let d = reach * (max(0, width) + max(0, height)) / 2
        return ((0, 0), (d, d))
    }

    /// The end point for a gradient layer (Core Animation's, SwiftUI's) that takes unit points and blends
    /// perpendicular to the axis in unit space, from its top left (x right, y down, 0...1 of the frame).
    /// Handing it `axis` divided by the frame turned the lines of one colour toward the frame's shape: 68°
    /// on a 1728×1084 window, not Arc's 45°. With the end at 2d·(w, h)/(w² + h²) they run at 45° in points.
    public static func unitEnd(width: Double, height: Double) -> (x: Double, y: Double) {
        let w = max(0, width), h = max(0, height)
        let n = w * w + h * h
        guard n > 0 else { return (1, 1) }
        let d = axis(width: w, height: h).end.x
        return (2 * d * w / n, 2 * d * h / n)
    }

    /// Where along the gradient (0...1) a point of the frame is.
    public static func position(x: Double, y: Double, width: Double, height: Double) -> Double {
        let a = axis(width: width, height: height)
        let dx = a.end.x - a.start.x, dy = a.end.y - a.start.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return 0 }
        return max(0, min(1, ((x - a.start.x) * dx + (y - a.start.y) * dy) / len2))
    }

    public struct RGBA: Equatable, Sendable {
        public var r, g, b, a: Double
        public init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    }

    /// `x` toward `y` by `t` (0...1): the colour in Oklab, opacity straight.
    public static func mix(_ x: RGBA, _ y: RGBA, _ t: Double) -> RGBA {
        let k = max(0, min(1, t))
        if k == 0 { return x }
        if k == 1 { return y }
        let p = Oklab(x), q = Oklab(y)
        let c = Oklab(L: p.L + (q.L - p.L) * k, a: p.a + (q.a - p.a) * k, b: p.b + (q.b - p.b) * k).rgb
        return RGBA(r: c.r, g: c.g, b: c.b, a: x.a + (y.a - x.a) * k)
    }

    /// The colour at `t` (0...1) along stops spread evenly from first to last.
    public static func color(_ stops: [RGBA], at t: Double) -> RGBA {
        guard let first = stops.first else { return RGBA(r: 0, g: 0, b: 0, a: 0) }
        guard stops.count > 1 else { return first }
        let p = max(0, min(1, t)) * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(p))
        return mix(stops[i], stops[i + 1], p - Double(i))
    }

    /// `count` colours spaced evenly from t = 0 to 1, for a gradient layer that blends linearly between
    /// its stops: close enough together, that is Arc's Oklab curve.
    public static func samples(_ stops: [RGBA], count: Int) -> [RGBA] {
        let n = max(2, count)
        return (0..<n).map { color(stops, at: Double($0) / Double(n - 1)) }
    }

    /// A theme's third colour as Arc draws it (#1581): Arc saves three colours as a two-colour gradient (`baseColors`,
    /// on the 45° axis above) and `overlayColors` [clear, third], a second gradient laid over the whole window from the
    /// top down. Clear at the top, it covers the base more and more toward the bottom. Fitted to offline Arc 1.177
    /// (red → blue with a green overlay, 64 points of a 1280×1084 window): the overlay's opacity is
    /// `overlayPeak · t^overlayCurve`, t from 0 at the top to 1 at the bottom, within 4.8/255 rms of Arc's pixels.
    /// Until #1581 Cra spread three colours along the diagonal, so the third landed in the bottom right corner and the
    /// second at the other two, which read as two colours swapped.
    public static let overlayPeak = 0.92
    public static let overlayCurve = 0.7

    /// The overlay's opacity (0...1) at `t`, 0 at the top of the window and 1 at its bottom.
    public static func overlayOpacity(at t: Double) -> Double {
        overlayPeak * pow(max(0, min(1, t)), overlayCurve)
    }

    /// `count` overlay opacities from the top (t = 0) to the bottom (t = 1), for a gradient layer that blends linearly
    /// between its stops; nine keep it within 1.5 % of the curve.
    public static func overlayOpacities(count: Int) -> [Double] {
        let n = max(2, count)
        return (0..<n).map { overlayOpacity(at: Double($0) / Double(n - 1)) }
    }

    /// The overlay layer's own opacity at `t` over a base drawn at `baseOpacity` (a see-through theme over its
    /// material): the overlay and the base then show in the proportion `overlayOpacity` gives them over an opaque base,
    /// so the third colour keeps Arc's share of the tint, and the material shows a little less where it is strongest.
    /// Over an opaque base it is `overlayOpacity` itself.
    public static func overlayLayerOpacity(at t: Double, baseOpacity: Double) -> Double {
        let r = overlayOpacity(at: t), a = max(0, min(1, baseOpacity))
        let d = 1 - r + a * r
        return d > 0 ? a * r / d : 0
    }

    /// A theme's colours as Arc lays them out: the first two blend along the axis and a third, when there is one, is
    /// the overlay. One colour is both ends of the base.
    public static func layers(_ colors: [String]) -> (base: [String], overlay: String?) {
        guard colors.count > 2 else { return (colors, nil) }
        return (Array(colors.prefix(2)), colors[2])
    }

    /// The colour at the top-down position `t` of a column whose base colour is `base`, with the overlay `overlay`
    /// (straight alpha over it, as a layer composites).
    public static func composite(base: RGBA, overlay: RGBA, at t: Double) -> RGBA {
        let a = overlayOpacity(at: t) * overlay.a
        return RGBA(r: base.r + (overlay.r - base.r) * a, g: base.g + (overlay.g - base.g) * a,
                    b: base.b + (overlay.b - base.b) * a, a: base.a + (1 - base.a) * a)
    }

    /// The part of the gradient (0...1) under a sidebar `sidebar` points wide, at the left or the `right` edge of a
    /// `width`×`height` window: from its top left corner to its bottom right one, widened to whole steps of 0.02, so
    /// that a window being resized gets a new one now and then. The docked sidebar's 328 pt end 0.66 of the way in a
    /// 1728×1084 window and 0.92 in a 927×1069 one, and reach the last color on the right. A `floating` sidebar's
    /// panel draws the whole gradient in its own width, whatever the window's size, also when it is drawn in that window.
    public static func stretch(sidebar: Double, right: Bool, floating: Bool, width: Double, height: Double) -> ClosedRange<Double> {
        guard !floating else { return 0...1 }
        let left = right ? max(0, width - sidebar) : 0
        let top = position(x: left, y: 0, width: width, height: height)
        let bottom = position(x: left + sidebar, y: height, width: width, height: height)
        return (top * 50).rounded(.down) / 50...min(1, (bottom * 50).rounded(.up) / 50)
    }

    /// What shows at both ends of `stretch`, opaque, in Display P3 numbers: `stops` at their opacity over `grey`, the
    /// material under a see-through space, with a third color's `overlay` over them, clear at the top and at its most
    /// at the bottom. With `fade`, a page's color that is opaque at the sidebar's top and fades to that opacity below it
    /// (PageTint.glassFade): both ends opaque, then both faded.
    public static func grounds(_ stops: [RGBA], overlay: RGBA?, over grey: Double, along stretch: ClosedRange<Double>,
                               fadingTo fade: Double? = nil) -> [RGB] {
        if let fade {
            return [1, fade].flatMap { alpha in
                grounds(stops.map { RGBA(r: $0.r, g: $0.g, b: $0.b, a: alpha) }, overlay: overlay, over: grey, along: stretch)
            }
        }
        return [(stretch.lowerBound, 0.0), (stretch.upperBound, 1.0)].map { t, down in
            let base = color(stops, at: t)
            var shown = RGB(base.r, base.g, base.b)
            if let overlay { shown = shown.mixed(with: RGB(overlay.r, overlay.g, overlay.b), overlayOpacity(at: down)) }
            let p = SpaceTheme.displayP3(RGB(grey, grey, grey).mixed(with: shown, base.a))
            func held(_ v: Double) -> Double { min(1, max(0, v)) }
            return RGB(held(p.r), held(p.g), held(p.b))
        }
    }

    struct Oklab {
        var L, a, b: Double
        init(L: Double, a: Double, b: Double) { self.L = L; self.a = a; self.b = b }

        init(_ c: RGBA) {
            func lin(_ v: Double) -> Double {
                let a = abs(v)
                let y = a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
                return v < 0 ? -y : y
            }
            let (r, g, b) = (lin(c.r), lin(c.g), lin(c.b))
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
            a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
            self.b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        }

        var rgb: (r: Double, g: Double, b: Double) {
            let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
            func enc(_ v: Double) -> Double {
                let a = abs(v)
                let y = a <= 0.0031308 ? a * 12.92 : 1.055 * pow(a, 1 / 2.4) - 0.055
                return v < 0 ? -y : y
            }
            return (enc(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                    enc(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                    enc(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
        }
    }
}
