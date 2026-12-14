import CraCore
import Testing

/// Arc 1.177's toast colours (Toasts.ShinyToastView): read from its binary, then measured offline in Arc 1.177 on a fake
/// home, one launch per theme, Edit ▸ Copy URL's toast captured by window id (14 Dec 2026).
struct ToastTonesTests {
    private func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
    private func page(_ r: Int, _ g: Int, _ b: Int) -> RGB { RGB(Double(r) / 255, Double(g) / 255, Double(b) / 255) }

    /// Whether the toast over `page` reads Arc's top and bottom, each channel within 3/255.
    private func readsArcs(_ tones: ToastTones, over page: RGB, top: [Int], bottom: [Int]) -> Bool {
        zip(bytes(tones.shown(over: page, at: 0)), top).allSatisfy { abs($0 - $1) <= 3 }
            && zip(bytes(tones.shown(over: page, at: 1)), bottom).allSatisfy { abs($0 - $1) <= 3 }
    }

    /// The reporter's theme, #1A1A1A. Arc's pill is darker than the page: 24 → 18.5 over 31 in the reporter's capture,
    /// 28 → 22 over 65 offline. Cra's read 118 → 99.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func aDarkGreyThemesToastIsDarkerThanThePage() {
        let tones = ToastTones(colors: ["#1A1A1A"])
        #expect(tones.dark)
        #expect(tones.text == .white)
        #expect(bytes(tones.fill) == [13, 13, 13], "Arc takes 0.05 off a dark grey's lightness")
        #expect(readsArcs(tones, over: page(31, 31, 31), top: [24, 24, 24], bottom: [18, 18, 18]),
                "\(bytes(tones.shown(over: page(31, 31, 31), at: 0))) → \(bytes(tones.shown(over: page(31, 31, 31), at: 1)))")
        #expect(readsArcs(tones, over: page(65, 65, 65), top: [28, 28, 28], bottom: [22, 22, 22]))
    }

    /// Arc's default theme in dark mode, #010220 / #1A001F at 0.8: nearly black in the window, a deep purple toast,
    /// 47/21/88 → 35/17/67 over its page of 65/57/75. The colours' plain average came out nearly black.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func theDefaultDarkThemesToastIsDeepPurple() {
        let tones = ToastTones(colors: ["#010220", "#1A001F"])
        #expect(tones.dark)
        #expect(readsArcs(tones, over: page(65, 57, 75), top: [47, 21, 88], bottom: [35, 17, 67]),
                "\(bytes(tones.shown(over: page(65, 57, 75), at: 0))) → \(bytes(tones.shown(over: page(65, 57, 75), at: 1)))")
    }

    /// A mid blue pair, #1E3A8A / #3B2A7A: a dark navy toast with white text, 39/41/106 → 30/32/81 over 85/85/131. A
    /// brightness rule on the plain average called it light, with black text.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func aBlueThemesToastIsDarkNavy() {
        let tones = ToastTones(colors: ["#1E3A8A", "#3B2A7A"])
        #expect(tones.dark)
        #expect(tones.text == .white)
        #expect(readsArcs(tones, over: page(85, 85, 131), top: [39, 41, 106], bottom: [30, 32, 81]),
                "\(bytes(tones.shown(over: page(85, 85, 131), at: 0))) → \(bytes(tones.shown(over: page(85, 85, 131), at: 1)))")
    }

    /// A light gradient takes a white sheen (40 % at the top, 20 % at the bottom) and black text.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1531"))
    func aLightThemeTakesAWhiteSheenAndBlackText() {
        let tones = ToastTones(colors: ["#F8D558", "#A4F454"])
        #expect(!tones.dark)
        #expect(tones.text == .black)
        #expect(tones.sheen == .white && tones.sheenTop == 0.4 && tones.sheenBottom == 0.2)
    }

    /// The fill and the white under it drawn as one layer show the same as the two.
    @Test func theOneLayerShowsWhatTheTwoDo() {
        let tones = ToastTones(colors: ["#3B2A7A"]), p = page(200, 120, 40)
        let (c, a) = tones.layer
        let one = RGB(p.r + (c.r - p.r) * a, p.g + (c.g - p.g) * a, p.b + (c.b - p.b) * a)
        let two = p.mixed(with: .white, ToastTones.underlay).mixed(with: tones.fill, ToastTones.fillOpacity)
        #expect(abs(one.r - two.r) < 1e-9 && abs(one.g - two.g) < 1e-9 && abs(one.b - two.b) < 1e-9)
    }

    /// A theme with no colours takes Arc's fallback, grey at 0.5, a light toast.
    @Test func noColoursIsArcsMiddleGrey() {
        let tones = ToastTones(colors: [])
        #expect(tones.fill == RGB(0.5, 0.5, 0.5))
        #expect(!tones.dark)
    }
}
