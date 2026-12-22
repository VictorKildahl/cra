import CraCore
import UIKit

/// The chrome's colours, sampled from Arc Search (docs/ios.md has the frames they came from).
enum Palette {
    static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    /// A colour as `#RRGGBB` in the given appearance, for CraCore's colour rules; nil when it has none.
    static func hex(_ color: UIColor?, traits: UITraitCollection) -> String? {
        guard let color else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.5 else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// A CraCore `#RRGGBB` colour as a UIColor; nil when it is not one.
    static func color(hex: String) -> UIColor? {
        HexColor.components(hex).map { UIColor(red: $0.r, green: $0.g, blue: $0.b, alpha: 1) }
    }

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    /// The search sheet's surface. Light from TapSmart's March 2025 screenshot: #f3f3f4 under the
    /// field, warming to #f3e6e8 at the keyboard (`sheetBottom`). (The 2024 footage had #fcfcfc.)
    /// Dark is Arc Search's incognito sheet, which is also how the sheet looks in dark mode.
    static let sheet = dynamic(light: rgb(0xf3f3f4), dark: rgb(0x2e2930))
    static let sheetBottom = dynamic(light: rgb(0xf3e6e8), dark: rgb(0x2e2930))
    /// The bar's top hairline: a slightly dark grey in either
    /// appearance, translucent black over the light material, a mid grey over the dark one.
    static let barEdge = dynamic(light: UIColor(white: 0, alpha: 0.16), dark: UIColor(white: 0.42, alpha: 0.55))
    /// The new tab drawer's one-pixel edge, a highlight: white at 50% over the light drawer, 20% over
    /// the dark one, as in jefvel's screenshots (30 Nov 2026).
    static let drawerEdge = dynamic(light: UIColor(white: 1, alpha: 0.5), dark: UIColor(white: 1, alpha: 0.2))
    /// The new tab drawer's haze over its material: white in light mode, a neutral dark grey in dark
    /// mode, fitted with `MobileNewTabDrawer.haze` to jefvel's screenshots (30 Nov 2026).
    static let drawerHaze = dynamic(light: .white, dark: rgb(0x3b3b3b))
    /// The bar's black in incognito, over its material.
    static let incognitoBar = rgb(0x0e0d0f)
    /// Dark mode's faint blue glow behind the rows (60fps.design's dark clip: #34394a at its middle).
    static let sheetGlow = dynamic(light: .clear, dark: rgb(0x343a4e))
    /// The search field: a flat grey in 2025 (#dbd9da, no edge); the 2024 footage had a
    /// lavender-to-pink gradient with a hairline.
    static let fieldLeading = dynamic(light: rgb(0xdbd9da), dark: rgb(0x433f44))
    static let fieldTrailing = dynamic(light: rgb(0xdbd9da), dark: rgb(0x433f44))
    /// A hairline laid over a fill so it reads a shade lighter than it, in either appearance.
    static let raisedHairlineOpacity: CGFloat = 0.1
    static let raisedHairline = UIColor.white.withAlphaComponent(raisedHairlineOpacity)
    /// The caret and selection.
    static let accent = dynamic(light: rgb(0x4a5fe6), dark: rgb(0x7f8eff))
    static let primaryText = dynamic(light: .black, dark: .white)
    /// The typed part of a completion, and the placeholder.
    static let secondaryText = dynamic(light: rgb(0x6f6e73), dark: rgb(0x9a999f))
    /// The page menu's grey: its tile labels and the footer's restore hint (MobilePageMenu.secondaryInk, #1744).
    static let menuSecondaryInk = dynamic(light: UIColor(white: 0, alpha: MobilePageMenu.secondaryInk.light),
                                          dark: UIColor(white: 1, alpha: MobilePageMenu.secondaryInk.dark))
    static let placeholder = dynamic(light: rgb(0xa2a0a5), dark: rgb(0x97979e))
    static let glyph = dynamic(light: rgb(0x2e2e30), dark: rgb(0xe6e6ea))
    /// "You're browsing Incognito" under the dark sheet's field.
    static let incognitoNote = rgb(0xc9c8cd)
    /// "Browse for Me" on a suggestion row.
    /// See-through, so the chip takes the sheet or the drawer's material under it rather than
    /// sitting on it as a dark slab.
    static let chipFill = dynamic(light: UIColor(white: 0, alpha: 0.06), dark: UIColor(white: 1, alpha: 0.1))
    static let chipBorder = dynamic(light: UIColor(white: 0, alpha: 0.05), dark: UIColor(white: 1, alpha: 0.08))
    /// The pill and the round buttons of the bottom bar, over the bar's blur.
    static let barControlFill = dynamic(light: UIColor(white: 0, alpha: 0.10), dark: UIColor(white: 1, alpha: 0.14))
    /// The bar's controls over a light page: dark grey ink and rim on a darker glass. The ink and
    /// glass from jefvel's screenshots (30 Nov 2026).
    static let lightBarGlyph = rgb(0x333333)
    static let lightBarControlFill = UIColor(white: 0, alpha: 0.08)
    /// The bar's controls over a dark page or incognito's black, in either appearance: white ink on
    /// a faint white glass with a brighter one-pixel rim (jefvel's screenshots, 30 Nov 2026).
    static let darkBarGlyph = UIColor.white
    static let darkBarControlFill = UIColor(white: 1, alpha: 0.09)
    static let darkBarBorder = UIColor(white: 1, alpha: 0.19)
    static let lightBarBorder = UIColor(white: 0, alpha: 0.18)
    /// The frosted incognito address field's placeholder and icons over a light page
    /// (`FieldStyle.lightInk`): a cool grey in light mode, a light grey in dark mode.
    static let fieldLightPageInk = dynamic(light: rgb(0xbbbcc2), dark: rgb(0xd8d8d8))
    /// The same controls floating over the tab switcher's backdrop.
    /// Dark: Victor's screenshot IMG_1896 (13 Nov), pill #3B3B4B and circles #40404D on #232333.
    static let switcherPillFill = dynamic(light: UIColor(red: 71 / 255, green: 58 / 255, blue: 190 / 255, alpha: 0.16), dark: UIColor(white: 1, alpha: 0.11))
    static let switcherButtonFill = dynamic(light: UIColor(red: 71 / 255, green: 58 / 255, blue: 190 / 255, alpha: 0.08), dark: UIColor(white: 1, alpha: 0.12))
    /// Their glyphs: pure white on the dark backdrop (IMG_1896).
    static let switcherGlyph = dynamic(light: rgb(0x2e2e30), dark: .white)
    /// The bar's controls floating over the empty home screen's dots: the recording's grey glass,
    /// #2f2f2f on #121212 in dark.
    static let homeButtonFill = dynamic(light: UIColor(white: 0, alpha: 0.07), dark: UIColor(white: 1, alpha: 0.13))
    /// The new tab drawer's address capsule, as in jefvel's screenshots (30 Nov 2026): a one-pixel
    /// rim at 20% (black in light mode, white in dark), the system's secondary label grey for the
    /// placeholder, and the mic and mask at 22% black in light mode, 50% white in dark.
    static let drawerFieldEdge = dynamic(light: UIColor(white: 0, alpha: 0.2), dark: UIColor(white: 1, alpha: 0.2))
    static let drawerFieldPlaceholder = UIColor.secondaryLabel
    static let drawerFieldIcon = dynamic(light: UIColor(white: 0, alpha: 0.22), dark: UIColor(white: 1, alpha: 0.5))
    static let barControlBorder = dynamic(light: UIColor(white: 0, alpha: 0.06), dark: UIColor(white: 1, alpha: 0.08))
}
