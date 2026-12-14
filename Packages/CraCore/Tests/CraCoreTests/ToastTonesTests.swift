import CraCore
import Testing

/// Arc 1.177's toast colours (Toasts.ShinyToastView, read from its binary): the theme's colours averaged at 80 % over
/// the page, a black or white sheen, white text on a dark toast.
struct ToastTonesTests {
    private func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }

    /// The reporter's theme, #1A1A1A, from the swatch next to black in both browsers. Arc's capture (#1531): the pill
    /// reads 24 at its top and 18.5 at its bottom over a page of 31, darker than the page. Cra's read 118 to 99.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func aDarkGreyThemesToastIsDarkerThanThePage() {
        let tones = ToastTones(colors: ["#1A1A1A", "#1A1A1A"])
        #expect(tones.dark)
        #expect(tones.text == .white)
        #expect(byte(tones.fill.r) == 26 && byte(tones.fill.g) == 26 && byte(tones.fill.b) == 26)
        let page = RGB(31 / 255, 31 / 255, 31 / 255)
        let top = byte(tones.shown(over: page, at: 0).r), bottom = byte(tones.shown(over: page, at: 1).r)
        #expect(top < 31 && bottom < top, "darker than the page, and darker still at the bottom (\(top) → \(bottom))")
        #expect(abs(top - 24) <= 3 && abs(bottom - 18) <= 3, "Arc's 24 → 18.5 (Cra \(top) → \(bottom))")
    }

    /// A two-colour gradient: the fill is the colours' average, not either one, and a light average takes a white
    /// sheen (40 % at the top, 20 % at the bottom) and black text.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func aLightGradientsToastIsItsColoursAverage() {
        let tones = ToastTones(colors: ["#F8D558", "#A4F454"])
        #expect(!tones.dark)
        #expect(tones.text == .black)
        #expect(tones.sheen == .white && tones.sheenTop == 0.4 && tones.sheenBottom == 0.2)
        #expect(byte(tones.fill.r) == 206 && byte(tones.fill.g) == 229 && byte(tones.fill.b) == 86)
    }

    /// Dark below a Display P3 brightness of 0.45, the way Arc splits them; a black sheen from 20 % to 40 %.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func darkBelowAP3BrightnessOf045() {
        let dark = ToastTones(colors: ["#707070"]), light = ToastTones(colors: ["#747474"])
        #expect(dark.dark && !light.dark, "0x70 is 0.439, 0x74 is 0.455")
        #expect(dark.sheen == .black && dark.sheenTop == 0.2 && dark.sheenBottom == 0.4)
        // A saturated blue is brighter in sRGB's terms than in P3's: #0000F0 is 0.94 in sRGB, under that in P3, still light.
        #expect(!ToastTones(colors: ["#0000F0"]).dark)
        // #600000: sRGB brightness 0.376, P3 0.35: dark.
        #expect(ToastTones(colors: ["#600000"]).dark)
    }

    /// A theme with no colours takes Arc's fallback, grey at 0.5, a light toast.
    @Test func noColoursIsArcsMiddleGrey() {
        let tones = ToastTones(colors: [])
        #expect(tones.fill == RGB(0.5, 0.5, 0.5))
        #expect(!tones.dark)
    }
}
