import CraCore
import Testing

/// Arc 1.172.1's sidebar + menu, measured live 9 Nov 2026 (offline Arc, sRGB window captures) on a gold
/// space (#F8D558: primaries shadedDark #6F5600, midTone #E9B300, tintedLight #FCEDBC in hex, whose blue Arc keeps
/// below sRGB, as built here) and on Arc's default theme
/// (shadedDark #212AFB, shaded #3139FB, midTone #8489FB, tintedLight #ECEDFE).
struct ArcMenuTonesTests {
    static func rgb(_ hex: Int) -> RGB { RGB(Double(hex >> 16 & 0xff) / 255, Double(hex >> 8 & 0xff) / 255, Double(hex & 0xff) / 255) }
    /// Channel gap as the screen shows it: a channel below sRGB (the gold's blue) shows as 0.
    static func gap(_ a: RGB, _ b: (Int, Int, Int)) -> Int {
        func c(_ v: Double) -> Int { Int((max(0, v) * 255).rounded()) }
        return [abs(c(a.r) - b.0), abs(c(a.g) - b.1), abs(c(a.b) - b.2)].max()!
    }

    static let gold = ArcMenuTones(shadedDark: RGB(0.4369, 0.3362, -0.0802), shaded: RGB(0.9136, 0.7032, -0.2314),
                                   midTone: RGB(0.9136, 0.7032, -0.2314), tintedLight: RGB(0.9890, 0.9306, 0.7378))
    static let arcDefault = ArcMenuTones(shadedDark: rgb(0x212AFB), shaded: rgb(0x3139FB), midTone: rgb(0x8489FB), tintedLight: rgb(0xECEDFE))

    @Test func fillIsTheDarkBackgroundExtraOfTheSpace() {
        #expect(Self.gap(Self.gold.fill, (17, 13, 0)) <= 1, "gold: \(Self.gold.fill)")
        #expect(Self.gap(Self.arcDefault.fill, (5, 6, 39)) <= 1, "default: \(Self.arcDefault.fill)")
    }

    @Test func hoverAndSeparatorsAreTheDarkHoverOverTheFill() {
        #expect(Self.gap(Self.gold.hover, (81, 70, 26)) <= 4, "gold: \(Self.gold.hover)")
        #expect(Self.gap(Self.arcDefault.hover, (47, 51, 145)) <= 5, "default: \(Self.arcDefault.hover)")
        #expect(Self.gold.separator == Self.gold.hover)
    }

    @Test func shortcutsAreTheDarkSubtitle() {
        #expect(Self.gap(Self.gold.shortcut, (126, 119, 94)) <= 1, "gold: \(Self.gold.shortcut)")
        #expect(Self.gap(Self.arcDefault.shortcut, (118, 119, 128)) <= 2, "default: \(Self.arcDefault.shortcut)")
    }

    /// #822: the menu takes the half of the space's palette that matches the Mac's appearance, as Arc 1.174.2 does
    /// (26 Nov 2026: the gold space captured with the Mac in Dark mode, then in Light mode; the reporter's Arc showed it
    /// light). The 9 Nov measurement above ran in Dark mode only, which is where "always dark" came from.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/822")) func inLightModeTheMenuTakesTheLightPalette() {
        // That gold space as Cra builds it from its colour: its shadedDark runs below sRGB in blue (-0.08) as Arc's
        // does, which the hex primaries above round to 0 (#1971: the light subtitle comes from shadedDark).
        let light = ArcMenuTones(theme: SpaceTheme(colors: ["#F8D558", "#A4F454"], intensity: 0.25, noise: 0.35, appearance: "light"),
                                 dark: false)
        #expect(Self.gap(light.fill, (254, 253, 252)) <= 2, "fill = light.backgroundExtra: \(light.fill)")
        #expect(Self.gap(light.separator, (226, 221, 200)) <= 3, "separators = light.hover: \(light.separator)")
        #expect(Self.gap(light.shortcut, (198, 187, 145)) <= 3, "shortcuts = light.subtitle: \(light.shortcut)")
        #expect(light.disabled == ArcMenuTones.disabledInkLight)
        #expect(light.ink == RGB(0, 0, 0), "black titles")
        // A plain grey space in Light mode (the reporter's) is light too.
        let grey = ArcMenuTones(theme: SpaceTheme(colors: ["#D1D1D6"], intensity: 0, noise: 0, appearance: "light"), dark: false)
        #expect(min(grey.fill.r, grey.fill.g, grey.fill.b) > 0.9, "light fill: \(grey.fill)")
    }

    /// #1971: in Light mode the shortcuts are Arc's `light.subtitle`, which Arc makes from the space's darkest shade (white
    /// mixed 0.4 with shadedDark), so they take the space's colour. Cra mixed the light tint with black instead, which only
    /// matched the gold space it was fitted on and drew a neutral grey on paler spaces (the reporter's pink space: Arc
    /// (213,177,167), Cra (198,196,195)). Values from Victor's Arc 1.178.1 StorableSidebar.json, 18 Dec 2026; the dark
    /// shortcuts were checked live the same day: (125,119,97) gold, (118,119,127) blue.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1971")) func lightShortcutsTakeTheSpacesDarkestShade() {
        let blue = ArcMenuTones(shadedDark: RGB(0.1224, 0.1661, 1.0259), shaded: RGB(0.1842, 0.2248, 1.0241),
                                midTone: RGB(0.5139, 0.5381, 1.0143), tintedLight: RGB(0.9261, 0.9298, 1.0022), dark: false)
        #expect(Self.gap(blue.shortcut, (165, 170, 258)) <= 1, "blue space: \(blue.shortcut)")
        let gold = ArcMenuTones(shadedDark: RGB(0.4369, 0.3362, -0.0802), shaded: RGB(0.9136, 0.7032, -0.2314),
                                midTone: RGB(0.9136, 0.7032, -0.2314), tintedLight: RGB(0.9890, 0.9306, 0.7378), dark: false)
        #expect(Self.gap(gold.shortcut, (198, 187, 145)) <= 1, "gold space: \(gold.shortcut)")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/822")) func inDarkModeTheMenuStaysDarkOnEverySpace() {
        let grey = ArcMenuTones(theme: SpaceTheme(colors: ["#D1D1D6"], intensity: 0, noise: 0, appearance: "light"), dark: true)
        #expect(max(grey.fill.r, grey.fill.g, grey.fill.b) < 0.12, "dark fill, as in Arc: \(grey.fill)")
        #expect(grey.shortcut.r > grey.fill.r + 0.2, "shortcuts read on the dark fill: \(grey.shortcut)")
        #expect(grey.disabled == ArcMenuTones.disabledInk && grey.ink == RGB(1, 1, 1))
        let pale = ArcMenuTones(theme: SpaceTheme(colors: ["#FFF6D8"], intensity: 0.2, noise: 0, appearance: "light"), dark: true)
        #expect(pale.fill.r < 0.1 && pale.fill.g < 0.1 && pale.fill.b < 0.1, "dark on a light space in Dark mode: \(pale.fill)")
    }
}
