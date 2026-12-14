import Foundation

/// The colours of Arc's toast (Toasts.ShinyToastView), read from Arc 1.177.0's binary and measured in it on
/// 14 Dec 2026 (#1531):
///
/// - Each of the theme's colours is moved in Display P3's HSL (ToastColors.swift): saturation +0.4 under 0.3, +0.2
///   under 0.7 (none under 0.1); lightness +0.3 under 0.1 for a grey, +0.15 under 0.1 otherwise, −0.05 under 0.45 or
///   over 0.95, +0.1 under 0.8, −0.25 above. The P3 numbers that come out are then read as sRGB (`colorWithRed:…`),
///   which is a little more saturated again. Dark colours come out vivid: the default dark theme's near-black
///   #010220 / #1A001F turns deep purple.
/// - The fill is those colours averaged channel by channel (`averageColor`), drawn at 80 % opacity, over a white layer
///   at 30 %, so the page shows through lightened. Measured: offline Arc 1.177, #1A1A1A over a page of 65 reads 28 → 22,
///   the default dark theme 47/21/88 → 35/17/67, a blue pair (#1E3A8A, #3B2A7A) 39/41/106 → 30/32/81; the reporter's
///   capture 24 → 18.5 over 31, and eight light themes (pastels, yellows, a light blue, Arc's default light theme)
///   and a dark red: each channel within 8/255 of this, most within 4.
/// - Over it, top to bottom, a sheen: black at 20 % to black at 40 % on a dark toast, white at 40 % to white at 20 % on a
///   light one.
/// - A one-pixel outline (1 / the screen's scale) of black at 30 %, inside the edge.
/// - A toast is dark when the fill's Display P3 HSL lightness is under 0.45. Arc picks the text from the fill blended
///   30 % toward black (dark) or white (light) and the same 0.45: white text on a dark toast, black on a light one.
///
/// A theme without colours takes Arc's fallback, grey at 0.5.
public struct ToastTones: Equatable, Sendable {
    /// The theme's colours after Arc's move, averaged (sRGB, 0...1 a channel).
    public let fill: RGB
    /// Drawn dark: white text, a black sheen.
    public let dark: Bool

    public static let fillOpacity = 0.8
    /// The white layer under the fill.
    public static let underlay = 0.3
    public static let outlineOpacity = 0.3
    /// Arc's line between a dark and a light toast, on the fill's Display P3 lightness.
    public static let darkBelow = 0.45

    public init(colors: [String]) {
        let comps = colors.compactMap(HexColor.components).map { Self.arcMove(RGB($0.r, $0.g, $0.b)) }
        if comps.isEmpty {
            fill = RGB(0.5, 0.5, 0.5)
        } else {
            let n = Double(comps.count)
            fill = RGB(comps.reduce(0) { $0 + $1.r } / n, comps.reduce(0) { $0 + $1.g } / n, comps.reduce(0) { $0 + $1.b } / n)
        }
        dark = Self.hsl(SpaceTheme.displayP3(fill)).l < Self.darkBelow
    }

    /// The sheen's colour: black over a dark toast, white over a light one.
    public var sheen: RGB { dark ? .black : .white }
    /// The sheen's opacity at the toast's top and bottom.
    public var sheenTop: Double { dark ? 0.2 : 0.4 }
    public var sheenBottom: Double { dark ? 0.4 : 0.2 }
    public var text: RGB { dark ? .white : .black }

    /// The fill and the white under it as one layer: the colour and opacity that show the same over any page.
    public var layer: (color: RGB, opacity: Double) {
        let a = 1 - (1 - Self.fillOpacity) * (1 - Self.underlay)
        let k = Self.fillOpacity / a, w = (1 - Self.fillOpacity) * Self.underlay / a
        return (RGB(fill.r * k + w, fill.g * k + w, fill.b * k + w), a)
    }

    /// What the toast shows over `page` at `t` (0 its top, 1 its bottom), each layer laid over the one below as
    /// Core Animation does, on the encoded values.
    public func shown(over page: RGB, at t: Double) -> RGB {
        let base = page.mixed(with: .white, Self.underlay).mixed(with: fill, Self.fillOpacity)
        return base.mixed(with: sheen, sheenTop + (sheenBottom - sheenTop) * min(1, max(0, t)))
    }

    /// Arc's move of one theme colour (ToastColors.swift): into Display P3, saturation and lightness stepped in HSL,
    /// and the P3 numbers kept as they are.
    static func arcMove(_ c: RGB) -> RGB {
        var (h, s, l) = hsl(SpaceTheme.displayP3(c))
        let ds = s < 0.1 ? 0 : s < 0.3 ? 0.4 : s < 0.7 ? 0.2 : 0
        let dl: Double
        if l < 0.1 { dl = s < 0.2 ? 0.3 : 0.15 }
        else if l < 0.45 || l > 0.95 { dl = -0.05 }
        else { dl = l < 0.8 ? 0.1 : -0.25 }
        s = min(1, max(0, s + ds))
        l = min(1, max(0, l + dl))
        return rgb(h: h, s: s, l: l)
    }

    static func hsl(_ c: RGB) -> (h: Double, s: Double, l: Double) {
        let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), l = (mx + mn) / 2
        guard mx > mn else { return (0, 0, l) }
        let d = mx - mn, s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        let h: Double
        if mx == c.r { h = (c.g - c.b) / d } else if mx == c.g { h = (c.b - c.r) / d + 2 } else { h = (c.r - c.g) / d + 4 }
        let t = h / 6
        return (t - t.rounded(.down), s, l)
    }

    static func rgb(h: Double, s: Double, l: Double) -> RGB {
        let q = l > 0.5 ? l + s - l * s : l * (1 + s), p = 2 * l - q
        func channel(_ t0: Double) -> Double {
            let t = t0 - t0.rounded(.down)
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return RGB(channel(h + 1.0 / 3), channel(h), channel(h - 1.0 / 3))
    }
}
