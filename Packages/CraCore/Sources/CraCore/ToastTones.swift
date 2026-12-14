import Foundation

/// The colours of Arc's toast (Toasts.ShinyToastView), read from Arc 1.177.0's binary on 14 Dec 2026 (#1531):
///
/// - The fill is the theme's colours averaged channel by channel (ToastColors.swift `averageColor` over the
///   gradient's `baseColors`, or the one colour of a one-colour theme), as an sRGB colour (`colorWithRed:…`), drawn at
///   80 % opacity, so a fifth of the page shows through.
/// - Over it, top to bottom, a sheen: black at 20 % to black at 40 % on a dark toast, white at 40 % to white at 20 % on a
///   light one.
/// - A one-pixel outline (1 / the screen's scale) of black at 30 %, inside the edge.
/// - A toast is dark when the fill's Display P3 brightness (HSB) is under 0.45. Arc picks the text from the fill
///   blended 30 % toward black (dark) or white (light) and the same 0.45: that is always white text on a dark toast
///   and black on a light one.
///
/// A theme without colours takes Arc's fallback, grey at 0.5. Before this, Cra drew a 1.171 toast (2 Nov 2026): the
/// theme's hue at a fixed brightness, which on a dark grey theme came out far lighter than the window (#1531).
public struct ToastTones: Equatable, Sendable {
    /// The theme's colours averaged (sRGB, 0...1 a channel).
    public let fill: RGB
    /// Drawn dark: white text, a black sheen.
    public let dark: Bool

    public static let fillOpacity = 0.8
    public static let outlineOpacity = 0.3
    /// Arc's line between a dark and a light toast, on the fill's Display P3 brightness.
    public static let darkBelow = 0.45

    public init(colors: [String]) {
        let comps = colors.compactMap(HexColor.components)
        if comps.isEmpty {
            fill = RGB(0.5, 0.5, 0.5)
        } else {
            let n = Double(comps.count)
            fill = RGB(comps.reduce(0) { $0 + $1.r } / n, comps.reduce(0) { $0 + $1.g } / n, comps.reduce(0) { $0 + $1.b } / n)
        }
        let p3 = SpaceTheme.displayP3(fill)
        dark = max(p3.r, p3.g, p3.b) < Self.darkBelow
    }

    /// The sheen's colour: black over a dark toast, white over a light one.
    public var sheen: RGB { dark ? .black : .white }
    /// The sheen's opacity at the toast's top and bottom.
    public var sheenTop: Double { dark ? 0.2 : 0.4 }
    public var sheenBottom: Double { dark ? 0.4 : 0.2 }
    public var text: RGB { dark ? .white : .black }

    /// What the toast shows over `page` at `t` (0 its top, 1 its bottom), each layer laid over the one below as
    /// Core Animation does, on the encoded values.
    public func shown(over page: RGB, at t: Double) -> RGB {
        let base = page.mixed(with: fill, Self.fillOpacity)
        return base.mixed(with: sheen, sheenTop + (sheenBottom - sheenTop) * min(1, max(0, t)))
    }
}
