import Foundation

/// How a space's own picture is drawn (not in Arc):
/// - A one-colour picture (such as a black SVG logo) always takes the theme's ink as a `.template`, both open and
///   closed, so it stays legible on dark themes just like an SF Symbol.
/// - A multicolour picture shows its `.ownColors` while its space is open, and renders as a two-shade `.duotone` in
///   the theme's ink while closed so its internal structure (such as a flag's bands) survives instead of flattening.
public enum SpaceIconTint {
    /// Pixels at least this opaque count; softer ones are the edges' antialiasing.
    static let minimumAlpha: UInt8 = 26
    /// Unpremultiplied channels this far apart (of 255) are still the same colour.
    static let tolerance = 24
    /// Ink opacity at the faint end of a duotone: distinct from full ink (~3:1) while still legible under the dock's
    /// 0.45 closed opacity.
    public static let duotoneMinStrength: Double = 0.34

    /// How a picture is drawn: in its own colours, as a single-ink template, or as a two-shade duotone.
    public enum Style: Equatable, Sendable {
        case ownColors
        case template
        case duotone
    }

    /// One-colour pictures always take the theme's ink as a template; multicolour pictures show full colour when their
    /// space is open and a two-shade duotone when closed.
    public static func style(open: Bool, isOneColor: Bool) -> Style {
        if isOneColor { return .template }
        return open ? .ownColors : .duotone
    }

    /// Which end of a multicolour picture's luminance range (`tone`, 0 = darkest, 1 = lightest) gets full ink:
    /// light mode maps dark pixels to full ink and light pixels to faint ink; dark mode reverses that, since the ink
    /// is light there.
    public static func duotoneStrength(tone: Double, dark: Bool) -> Double {
        let clamped = min(1, max(0, tone))
        let weight = dark ? clamped : (1 - clamped)
        return duotoneMinStrength + (1 - duotoneMinStrength) * weight
    }

    /// A picture as a view draws it: its bytes, and the rendering style applied.
    public struct Drawn: Equatable, Sendable {
        public let data: Data
        public let style: Style
        public init(data: Data, style: Style) { self.data = data; self.style = style }
    }

    /// The same picture switching rendering styles (a multicolour picture opening or closing between duotone and
    /// full colour) crossfades; a picture shown, changed, removed, or staying a template does not.
    public static func crossfades(from old: Drawn?, to new: Drawn?) -> Bool {
        guard let old, let new else { return false }
        return old.data == new.data && old.style != new.style
    }

    /// `rgba`: 8-bit RGBA pixels, premultiplied. True when the picture has opaque pixels and they share one colour.
    public static func isOneColor(rgba: [UInt8]) -> Bool {
        var first: (Int, Int, Int)?
        var i = 0
        while i + 3 < rgba.count {
            let a = Int(rgba[i + 3])
            if a >= Int(minimumAlpha) {
                let c = (Int(rgba[i]) * 255 / a, Int(rgba[i + 1]) * 255 / a, Int(rgba[i + 2]) * 255 / a)
                if let f = first {
                    if abs(c.0 - f.0) > tolerance || abs(c.1 - f.1) > tolerance || abs(c.2 - f.2) > tolerance { return false }
                } else {
                    first = c
                }
            }
            i += 4
        }
        return first != nil
    }

    /// Maps premultiplied 8-bit RGBA pixels into a two-shade duotone of `ink` for light (`dark == false`) or dark
    /// (`dark == true`) appearance, stretching the picture's own luminance range so even close colours keep their
    /// bands cleanly separated.
    public static func duotoneRGBA(rgba: [UInt8], ink: (r: UInt8, g: UInt8, b: UInt8, a: UInt8), dark: Bool) -> [UInt8] {
        var minL = 1.0, maxL = 0.0
        var i = 0
        while i + 3 < rgba.count {
            let a = Int(rgba[i + 3])
            if a >= Int(minimumAlpha) {
                let l = luminance(premultipliedR: rgba[i], g: rgba[i + 1], b: rgba[i + 2], a: a)
                if l < minL { minL = l }
                if l > maxL { maxL = l }
            }
            i += 4
        }
        let span = maxL - minL
        let inkR = Double(ink.r), inkG = Double(ink.g), inkB = Double(ink.b), inkA = Double(ink.a) / 255.0
        var out = [UInt8](repeating: 0, count: rgba.count)
        i = 0
        while i + 3 < rgba.count {
            let a = Int(rgba[i + 3])
            if a > 0 {
                let l = luminance(premultipliedR: rgba[i], g: rgba[i + 1], b: rgba[i + 2], a: a)
                let tone = span > 0.05 ? (l - minL) / span : l
                let strength = duotoneStrength(tone: tone, dark: dark)
                let outA = (Double(a) / 255.0) * inkA * strength
                out[i] = UInt8(min(255, max(0, (inkR * outA).rounded())))
                out[i + 1] = UInt8(min(255, max(0, (inkG * outA).rounded())))
                out[i + 2] = UInt8(min(255, max(0, (inkB * outA).rounded())))
                out[i + 3] = UInt8(min(255, max(0, (255.0 * outA).rounded())))
            }
            i += 4
        }
        return out
    }

    private static func luminance(premultipliedR r: UInt8, g: UInt8, b: UInt8, a: Int) -> Double {
        let rf = min(1.0, Double(r) / Double(a))
        let gf = min(1.0, Double(g) / Double(a))
        let bf = min(1.0, Double(b) / Double(a))
        return 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
    }
}
