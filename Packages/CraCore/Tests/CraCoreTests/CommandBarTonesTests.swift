import CraCore
import Testing

/// Arc 1.172.1's ⌘T bar, measured live 9 Nov 2026 (offline Arc, sRGB window captures, Mac in Dark mode)
/// on a gold space (#F8D558: shadedDark #6F5600, midTone #E9B300, tintedLight #FCEDBC in hex, whose blue Arc keeps
/// below sRGB, as built here) and on Arc's default theme
/// (shadedDark #212AFB, shaded #3139FB, midTone #8489FB, tintedLight #ECEDFE). The panel under the
/// selected row reads ≈ 28 grey where it sits on the page.
struct CommandBarTonesTests {
    static func rgb(_ hex: Int) -> RGB { RGB(Double(hex >> 16 & 0xff) / 255, Double(hex >> 8 & 0xff) / 255, Double(hex & 0xff) / 255) }
    static let panel = RGB(28 / 255, 28 / 255, 28 / 255)
    /// Channel gap as the screen shows it: a channel below sRGB (the gold's blue) shows as 0.
    static func gap(_ a: RGB, _ b: (Int, Int, Int)) -> Int {
        func c(_ v: Double) -> Int { Int((max(0, v) * 255).rounded()) }
        return [abs(c(a.r) - b.0), abs(c(a.g) - b.1), abs(c(a.b) - b.2)].max()!
    }
    static func onPanel(_ c: ArcThemeData.Color) -> RGB { panel.mixed(with: c.rgb, c.alpha) }

    static let gold = CommandBarTones(shadedDark: RGB(0.4369, 0.3362, -0.0802), shaded: RGB(0.9136, 0.7032, -0.2314),
                                      midTone: RGB(0.9136, 0.7032, -0.2314), tintedLight: RGB(0.9890, 0.9306, 0.7378), dark: true)
    static let arcDefault = CommandBarTones(shadedDark: rgb(0x212AFB), shaded: rgb(0x3139FB), midTone: rgb(0x8489FB), tintedLight: rgb(0xECEDFE), dark: true)

    @Test func theSelectedRowIsTheSpacesFocusColour() {
        #expect(Self.gap(Self.onPanel(Self.gold.selection), (121, 104, 33)) <= 8, "gold: \(Self.onPanel(Self.gold.selection))")
        #expect(Self.gap(Self.onPanel(Self.arcDefault.selection), (70, 77, 219)) <= 8, "default: \(Self.onPanel(Self.arcDefault.selection))")
        #expect(Self.gold.selection != Self.arcDefault.selection, "a themed space doesn't get the default theme's indigo")
    }

    @Test func theInfoBadgeIsTheSpacesBackgroundExtra() {
        #expect(Self.gap(Self.gold.badge, (17, 13, 0)) <= 1)
        #expect(Self.gap(Self.arcDefault.badge, (5, 6, 39)) <= 1)
    }
}

/// Arc's dark ⌘T bar is see-through: (26,26,26) over a black page (#502 screenshot, and 3 Nov's YouTube
/// splash), ≈ 45–48 over a white one (Jelena's research on #502; (48,48,48)–(51,50,50) over light pages on
/// 9 Nov). Cra's tint sits on a `.hudWindow` material that comes out at 27 over black, 97 over 128 grey and
/// 169 over white (measured 20 Nov 2026 on macOS 26, dark appearance, sRGB), and the tint blends over it.
struct CommandBarPanelTests {
    static let material = (black: 27.0, grey: 96.5, white: 168.5)
    static func bar(over material: Double) -> Double {
        let p = CommandBarTones.panel(dark: true)
        return p.alpha * p.rgb.g * 255 + (1 - p.alpha) * material
    }
    static func row(_ tones: CommandBarTones, over bar: Double) -> Double {
        let s = tones.selection
        return s.alpha * s.rgb.g * 255 + (1 - s.alpha) * bar
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/502"))
    func theDarkBarTakesOnThePageBehindItLikeArcs() {
        #expect(abs(Self.bar(over: Self.material.black) - 26) <= 2, "over black: \(Self.bar(over: Self.material.black))")
        #expect(abs(Self.bar(over: Self.material.white) - 47) <= 2, "over white: \(Self.bar(over: Self.material.white))")
        let grey = Self.bar(over: Self.material.grey)
        #expect(grey > Self.bar(over: Self.material.black) && grey < Self.bar(over: Self.material.white))
        let p = CommandBarTones.panel(dark: true)
        #expect(p.rgb.r == p.rgb.g && p.rgb.g == p.rgb.b, "Arc's panel is neutral grey")
    }

    /// The selected row was fitted over a ≈ 28 panel (CommandBarTonesTests); over Cra's old 45–48 bar the
    /// darkest theme's row came out darker than the bar around it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/502"))
    func theDarkestThemesSelectedRowIsLighterThanTheBarOverADarkPage() {
        let black = CommandBarTones(theme: SpaceTheme(colors: ["#000000"], intensity: 1, noise: 0, appearance: "dark"), dark: true)
        let bar = Self.bar(over: Self.material.black)
        #expect(Self.row(black, over: bar) > bar + 6, "row \(Self.row(black, over: bar)) on bar \(bar)")
        #expect(abs(bar - CommandBarTonesTests.panel.g * 255) <= 3, "the bar is the panel the selected row was fitted on")
    }
}
