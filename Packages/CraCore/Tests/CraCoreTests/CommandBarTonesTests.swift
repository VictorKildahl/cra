import CraCore
import Foundation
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

    /// Arc 1.178 live, 19 Dec 2026 (Victor's gold space, the one above, Mac in Dark mode): the field fills text it
    /// completed inline and text selected by hand with (125,119,97), opaque, on the (25,25,25) bar: the space's
    /// subtitle colour (Arc stores (126,119,94)), not the selected row's focus colour ((115,101,45) on the bar).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2115"))
    func theFieldsSelectionIsTheSpacesSubtitleColour() {
        #expect(Self.gap(Self.gold.fieldSelection, (125, 119, 97)) <= 4, "gold: \(Self.gold.fieldSelection)")
    }

    /// On a grey or black space the selected row's colour is a faint grey a shade above the dark bar, so text
    /// completed or selected in the field barely showed (c0nfsd, #2115). The subtitle colour stands well clear of it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2115"))
    func aGreySpacesFieldSelectionStandsOutOnTheDarkBar() {
        for hex in ["#808080", "#3A3A3A", "#000000"] {
            let tones = CommandBarTones(theme: SpaceTheme(colors: [hex], intensity: 1, noise: 0, appearance: "dark"), dark: true)
            let fill = tones.fieldSelection
            let lift = (0.2126 * fill.r + 0.7152 * fill.g + 0.0722 * fill.b) * 255 - Self.panel.g * 255
            #expect(lift >= 60, "\(hex): \(fill) is only \(lift) above the bar")
        }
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

    @Test(.bug("https://github.com/crabrowser/cra/issues/502"))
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
    @Test(.bug("https://github.com/crabrowser/cra/issues/502"))
    func theDarkestThemesSelectedRowIsLighterThanTheBarOverADarkPage() {
        let black = CommandBarTones(theme: SpaceTheme(colors: ["#000000"], intensity: 1, noise: 0, appearance: "dark"), dark: true)
        let bar = Self.bar(over: Self.material.black)
        #expect(Self.row(black, over: bar) > bar + 6, "row \(Self.row(black, over: bar)) on bar \(bar)")
        #expect(abs(bar - CommandBarTonesTests.panel.g * 255) <= 3, "the bar is the panel the selected row was fitted on")
    }
}

/// Liquid Glass command bar (Discussion #2011, not in Arc): off by default, only where macOS draws Liquid Glass and
/// Reduce Transparency is off, and its tint is thinner than the frosted panel's so the glass shows.
struct CommandBarGlassTests {
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2011"))
    func theBarWearsGlassOnlyWhenAskedAndDrawable() throws {
        var settings = AppSettings()
        #expect(!settings.liquidGlassCommandBar)
        #expect(!settings.commandBarGlass(supported: true, reduceTransparency: false))
        settings.liquidGlassCommandBar = true
        #expect(settings.commandBarGlass(supported: true, reduceTransparency: false))
        #expect(!settings.commandBarGlass(supported: false, reduceTransparency: false))
        #expect(!settings.commandBarGlass(supported: true, reduceTransparency: true))
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.liquidGlassCommandBar)
        #expect(UsageStats.reportedSettings.contains("liquidGlassCommandBar"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/2011"))
    func theGlassTintIsThinnerThanThePanelsInTheSameColour() {
        for dark in [true, false] {
            let panel = CommandBarTones.panel(dark: dark), glass = CommandBarTones.glassPanel(dark: dark)
            #expect(glass.rgb == panel.rgb)
            #expect(glass.alpha < panel.alpha && glass.alpha >= 0.4)
        }
    }

    /// macOS 26's glasses behind the bar's window, untinted, over a white, a mid-grey and a black page (measured 22 Dec
    /// 2026, sRGB window captures).
    static func glass(_ glass: CommandBarTones.Glass, dark: Bool) -> [Double] {
        switch (glass, dark) {
        case (.clear, true): [207, 116, 25]
        case (.regular, true): [99, 66, 33]
        case (.clear, false): [244, 158, 71]
        case (.regular, false): [247, 210, 172]
        }
    }

    /// On a white page the dark glass bar came to a mid grey: "Switch to Tab" was gone and the titles faint
    /// (baptistechretien, #2433). Titles need WCAG's 4.5 over any page, the quieter words what Arc's own bar gives them
    /// over a white page.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2433"), arguments: [true, false])
    func theRowsReadOnTheGlassOverAnyPage(dark: Bool) {
        let tint = CommandBarTones.glassPanel(dark: dark), second = CommandBarTones.secondaryText(dark: dark, glass: true)
        let title = dark ? ArcThemeData.Color(RGB(0.84, 0.84, 0.84), 1) : ArcThemeData.Color(.black, 0.85)
        func contrast(_ text: ArcThemeData.Color, on bar: RGB) -> Double { AskOnPageTone.contrast(rgb(bar.mixed(with: text.rgb, text.alpha)), rgb(bar)) }
        func rgb(_ c: RGB) -> (Double, Double, Double) { (c.r, c.g, c.b) }
        for page in Self.glass(CommandBarTones.glass, dark: dark) {
            let bar = RGB(page / 255, page / 255, page / 255).mixed(with: tint.rgb, tint.alpha)
            #expect(contrast(title, on: bar) >= 4.5, "title on \(bar.g * 255): \(contrast(title, on: bar))")
            #expect(contrast(second, on: bar) >= 2.9, "second on \(bar.g * 255): \(contrast(second, on: bar))")
        }
    }

    /// A black space's selected row was 48 on a 35 bar over a dark page, darker than the bar over a white one (78 on macOS
    /// 27.3) and the same as the bar over a mid grey (c0nfsd's screenshots, 23 Dec 2026).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2433"), arguments: ["#000000", "#3A3A3A", "#808080", "#1B2A4A", "#7A1F1F", "#1F5A3A", "#F8D558"])
    func theSelectedRowStandsOutOnDarkGlassOverAnyPage(hex: String) {
        let tones = CommandBarTones(theme: SpaceTheme(colors: [hex], intensity: 0.5, noise: 0, appearance: "dark"), dark: true)
        let row = tones.selection(dark: true, glass: true)
        for bar in stride(from: 28.0, through: 82, by: 2) {
            let shown = RGB(bar / 255, bar / 255, bar / 255).mixed(with: row.rgb, row.alpha)
            #expect(max(shown.r, shown.g, shown.b) * 255 >= bar + 22, "\(hex): \(shown) on \(bar)")
            #expect(AskOnPageTone.contrast((1, 1, 1), (shown.r, shown.g, shown.b)) >= 4.5, "\(hex): the white title on \(shown)")
        }
        #expect(tones.selection(dark: true, glass: false) == tones.selection, "without glass the row is Arc's")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2433"))
    func withoutGlassTheQuieterWordsAreArcs() {
        #expect(CommandBarTones.secondaryText(dark: true, glass: false) == ArcThemeData.Color(RGB(0.46, 0.46, 0.46), 1))
        #expect(CommandBarTones.secondaryText(dark: false, glass: false) == ArcThemeData.Color(.black, 0.4))
    }
}
