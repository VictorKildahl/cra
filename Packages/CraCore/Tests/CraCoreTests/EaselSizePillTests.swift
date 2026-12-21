import CraCore
import Testing

/// "Text box's Aa pill stays dark in Light appearance", and is about two-thirds the width of Arc's (#2243). Arc 1.178.2,
/// measured 21 Dec 2026: white with dark glyphs in Light, black with light glyphs in Dark, 36 × 80 pt with a point toward
/// the box, 14 pt from it, centred on a one-line box.
struct EaselSizePillTests {
    /// An 8-bit channel of `ink` laid over `under` (0 or 255), as a screenshot shows it.
    func shown(_ channel: Double, _ alpha: Double, over under: Double) -> Int { Int((channel * 255 * alpha + under * (1 - alpha)).rounded()) }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2243"))
    func thePillFollowsTheAppearance() {
        let light = EaselTones(dark: false), dark = EaselTones(dark: true)
        #expect(light.pillFill == .init(1, 1, 1), "white in Light (Arc's FloatingElementBackground)")
        #expect(dark.pillFill == .init(0, 0, 0), "black in Dark")
        // What Arc's pixels read: the Aa #262626 and the + and − #C3C3C3 on white; #D8D8D8 and #3B3B3B on black.
        #expect(shown(light.pillText.r, light.pillText.alpha, over: 255) == 38)
        #expect(shown(light.pillStep.r, light.pillStep.alpha, over: 255) == 196)
        #expect(shown(dark.pillText.r, dark.pillText.alpha, over: 0) == 217)
        #expect(shown(dark.pillStep.r, dark.pillStep.alpha, over: 0) == 59)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2243"))
    func thePillIsArcsSizeBesideTheBox() {
        let oneLine = Easel.Rect(x: 300, y: 200, width: 240, height: 27)
        let pill = Easel.SizePill.frame(beside: oneLine)
        #expect(pill.width == 36 && pill.height == 80, "Arc's 36 × 80 pt, not 24 × 72")
        #expect(pill.x + pill.width + Easel.SizePill.gap == oneLine.x, "14 pt clear of the box")
        #expect(pill.y + pill.height / 2 == oneLine.y + oneLine.height / 2, "centred on a box shorter than itself")
        let title = Easel.Rect(x: 400, y: 52, width: 894, height: 103)
        #expect(Easel.SizePill.frame(beside: title).y == title.y, "level with the top of a taller one")
        #expect(Easel.SizePill.pointDepth < Easel.SizePill.gap, "its point stops short of the box")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2243"))
    func plusAaAndMinusSitInThreeRows() {
        typealias P = Easel.SizePill
        #expect([P.middle(of: .bigger), P.middle(of: .style), P.middle(of: .smaller)] == [16, 40, 64], "Arc's glyphs at 16, 40 and 64 pt")
        #expect(P.button(atY: 1) == .bigger && P.button(atY: 27) == .bigger)
        #expect(P.button(atY: 28) == .style && P.button(atY: 51) == .style)
        #expect(P.button(atY: 52) == .smaller && P.button(atY: 79) == .smaller)
    }
}
