import CraCore
import Testing

/// Arc's semantic palette, as it stores it for a space (a gold theme, #F8D558: shadedDark #6F5600, midTone
/// #E9B300, tintedLight #FCEDBC in hex, whose blue runs below sRGB as Arc stores it), against what ArcThemeData
/// builds from the same primaries.
struct ArcThemeDataTests {
    static func rgb(_ hex: Int) -> RGB { RGB(Double(hex >> 16 & 0xff) / 255, Double(hex >> 8 & 0xff) / 255, Double(hex & 0xff) / 255) }
    static let sd = RGB(0.4369, 0.3362, -0.0802), mid = RGB(0.9136, 0.7032, -0.2314), tl = RGB(0.9890, 0.9306, 0.7378)

    static func channelGap(_ a: String, _ b: String) -> Int {
        func parts(_ s: String) -> [Int] { stride(from: 1, to: 7, by: 2).map { Int(s.dropFirst($0).prefix(2), radix: 16)! } }
        return zip(parts(a), parts(b)).map { abs($0 - $1) }.max()!
    }

    @Test(arguments: [
        (false, "title", "#211A00"), (false, "background", "#F1EEE3"), (false, "backgroundExtra", "#FEFDFC"),
        (false, "foregroundPrimary", "#E9B300"), (false, "foregroundTertiary", "#FCEDBC"), (false, "maxContrastColor", "#6F5600"),
        (false, "hover", "#E2DDC8"), (false, "subtitle", "#C6BB91"), (false, "focus", "#B7AA75"),
        (true, "title", "#E9E6D6"), (true, "background", "#211A00"), (true, "backgroundExtra", "#110D00"),
        (true, "foregroundPrimary", "#FCEDBC"), (true, "subtitle", "#7E775E"), (true, "cutoutColor", "#6F5600"),
        (true, "focus", "#8B7721CE"), (true, "hover", "#9684367A"),
    ])
    func matchesArcsStoredPalette(dark: Bool, slot: String, arc: String) throws {
        let ours = try #require(ArcThemeData.palette(shadedDark: Self.sd, shaded: Self.mid, midTone: Self.mid, tintedLight: Self.tl, dark: dark)
            .first { $0.0 == slot }).1.css
        let full = arc.count == 7 ? arc + "FF" : arc
        #expect(abs(Int(ours.suffix(2), radix: 16)! - Int(full.suffix(2), radix: 16)!) <= 1, "Arc's alpha, always written")
        #expect(Self.channelGap(ours, full) <= 9, "\(slot): \(ours) vs Arc's \(full)")
    }

    /// #1971: Arc's light `subtitle` is white mixed 0.4 with shadedDark on every space (Victor's Arc 1.178.1,
    /// StorableSidebar.json 18 Dec 2026: a gold and a blue space, both exact to 1/255), not black mixed with tintedLight.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1971"), arguments: [
        (RGB(0.4369, 0.3362, -0.0802), RGB(0.9136, 0.7032, -0.2314), RGB(0.9890, 0.9306, 0.7378), "#C6BB91FF"),
        (RGB(0.1224, 0.1661, 1.0259), RGB(0.5139, 0.5381, 1.0143), RGB(0.9261, 0.9298, 1.0022), "#A5AAFFFF"),
    ])
    func lightSubtitleIsWhiteMixedWithShadedDark(sd: RGB, mid: RGB, tl: RGB, arc: String) throws {
        let ours = try #require(ArcThemeData.palette(shadedDark: sd, shaded: mid, midTone: mid, tintedLight: tl, dark: false)
            .first { $0.0 == "subtitle" }).1.css
        #expect(Self.channelGap(ours, arc) <= 1, "light subtitle: \(ours) vs Arc's \(arc)")
    }

    /// #1971 follow-up: Arc's `focus` and `hover` are white mixed with shadedDark at 0.5 and 0.2 (light) and at
    /// 0.65/0.8075 and 0.35/0.48 under alphas 0.8075 and 0.48 (dark), exact to 1/255 on both of Victor's spaces
    /// (Arc 1.178.1, StorableSidebar.json 18 Dec 2026, gold and blue). The earlier fit was off by up to 10/255.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1971"), arguments: [
        (RGB(0.4369, 0.3362, -0.0802), false, "focus", "#B7AA75FF", 1.0), (RGB(0.4369, 0.3362, -0.0802), false, "hover", "#E2DDC8FF", 1.0),
        (RGB(0.4369, 0.3362, -0.0802), true, "focus", "#8B7721CE", 0.8075), (RGB(0.4369, 0.3362, -0.0802), true, "hover", "#9684367A", 0.48),
        (RGB(0.1224, 0.1661, 1.0259), false, "focus", "#8F95FFFF", 1.0), (RGB(0.1224, 0.1661, 1.0259), false, "hover", "#D2D4FFFF", 1.0),
        (RGB(0.1224, 0.1661, 1.0259), true, "focus", "#4B54FFCE", 0.8075), (RGB(0.1224, 0.1661, 1.0259), true, "hover", "#5C64FF7A", 0.48),
    ])
    func focusAndHoverAreArcsStoredMixes(sd: RGB, dark: Bool, slot: String, arc: String, alpha: Double) throws {
        let ours = try #require(ArcThemeData.palette(shadedDark: sd, shaded: sd, midTone: sd, tintedLight: .white, dark: dark)
            .first { $0.0 == slot }).1
        #expect(Self.channelGap(ours.css, arc) <= 1, "\(dark ? "dark" : "light") \(slot): \(ours.css) vs Arc's \(arc)")
        #expect(abs(ours.alpha - alpha) < 0.0001, "\(dark ? "dark" : "light") \(slot) alpha \(ours.alpha) vs Arc's \(alpha)")
    }

    @Test func declaresEveryNameArcUses() {
        let css = ArcThemeData.declarations(palette: ArcThemeData.palette(shadedDark: Self.sd, shaded: Self.mid, midTone: Self.mid, tintedLight: Self.tl, dark: false),
                                            gradient: ["#F8D558", "#A4F454"])
        for name in ["title", "subtitle", "background", "backgroundExtra", "foregroundPrimary", "foregroundSecondary",
                     "foregroundTertiary", "focus", "hover", "cutoutColor", "maxContrastColor", "minContrastColor"] {
            #expect(css.contains("--arc-palette-\(name): #"))
        }
        #expect(css.contains("--arc-background-gradient-color1: #A4F454FF;"))
    }

    /// Measured live on Arc's default blue palette, dark scheme, 7 Nov 2026: what a page read from
    /// getComputedStyle, against the palette built from that palette's primaries (shadedDark #212AFB,
    /// shaded #3139FB, midTone #8489FB, tintedLight #ECEDFE, read off the same page).
    @Test(arguments: [
        ("title", "#DEDFFDFF"), ("subtitle", "#76777FFF"), ("background", "#0A0D4BFF"), ("backgroundExtra", "#050625FF"),
        ("foregroundPrimary", "#ECEDFEFF"), ("foregroundSecondary", "#8489FBFF"), ("foregroundTertiary", "#3139FBFF"),
        ("focus", "#4D54FBCE"), ("hover", "#5D64FB7A"), ("cutoutColor", "#212AFBFF"), ("maxContrastColor", "#ECEDFEFF"),
        ("minContrastColor", "#212AFBFF"),
    ])
    func matchesArcLiveOnItsDefaultTheme(slot: String, arc: String) throws {
        let palette = ArcThemeData.palette(shadedDark: Self.rgb(0x212AFB), shaded: Self.rgb(0x3139FB), midTone: Self.rgb(0x8489FB),
                                           tintedLight: Self.rgb(0xECEDFE), dark: true)
        let ours = try #require(palette.first { $0.0 == slot }).1.css
        #expect(abs(Int(ours.suffix(2), radix: 16)! - Int(arc.suffix(2), radix: 16)!) <= 1, "alpha within a level")
        #expect(Self.channelGap(ours, arc) <= 10, "\(slot): \(ours) vs Arc's \(arc)")
    }

    /// Measured live on Victor's gold space (dark scheme), 7 Nov 2026, against its primaries read off
    /// the same page (shadedDark #6B5709, shaded = midTone #E1B514, tintedLight #FAEEC2).
    @Test(arguments: [
        ("title", "#E9E6D7FF"), ("subtitle", "#7D7761FF"), ("background", "#201A00FF"), ("backgroundExtra", "#100D00FF"),
        ("foregroundPrimary", "#FAEEC2FF"), ("foregroundTertiary", "#E1B514FF"), ("focus", "#887832CE"), ("hover", "#9384437A"),
    ])
    func matchesArcLiveOnAGoldSpace(slot: String, arc: String) throws {
        let palette = ArcThemeData.palette(shadedDark: Self.rgb(0x6B5709), shaded: Self.rgb(0xE1B514), midTone: Self.rgb(0xE1B514),
                                           tintedLight: Self.rgb(0xFAEEC2), dark: true)
        let ours = try #require(palette.first { $0.0 == slot }).1.css
        #expect(abs(Int(ours.suffix(2), radix: 16)! - Int(arc.suffix(2), radix: 16)!) <= 1)
        #expect(Self.channelGap(ours, arc) <= 10, "\(slot): \(ours) vs Arc's \(arc)")
    }
}
