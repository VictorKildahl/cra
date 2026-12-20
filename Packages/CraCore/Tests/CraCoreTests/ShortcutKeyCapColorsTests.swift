import CraCore
import Foundation
import Testing

/// Settings ▸ Shortcuts' big keys take the Mac's accent colour, as Arc's do (#2156).
struct ShortcutKeyCapColorsTests {
    private func close(_ a: RGB, _ b: RGB, within d: Double = 0.035) -> Bool {
        abs(a.r - b.r) <= d && abs(a.g - b.g) <= d && abs(a.b - b.b) <= d
    }

    /// A red accent gives red keys: the rim and glyph are the accent, the cap a pale red, lighter at the top.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2156"))
    func theKeysTakeTheAccentColour() {
        let red = RGB(1, 0.231, 0.188)
        let keys = ShortcutKeyCapColors(accent: red)
        #expect(keys.rim == red && keys.glyph == red)
        #expect(keys.capTop.r == 1 && keys.capTop.g > 0.85 && keys.capTop.b > 0.85, "a pale red cap, not blue")
        #expect(keys.capTop.g > keys.capBottom.g && keys.capBottom.g > red.g, "lighter at the top, still lighter than the rim")
    }

    /// With the blue accent the cap is the pale blue Cra drew before (0.86 0.92 1 → 0.70 0.80 0.97).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2156"))
    func theBlueAccentKeepsTheBlueCap() {
        let keys = ShortcutKeyCapColors(accent: RGB(0, 0.478, 1))
        #expect(close(keys.capTop, RGB(0.86, 0.92, 1)))
        #expect(close(keys.capBottom, RGB(0.70, 0.80, 0.97)))
    }
}

/// The list's key chips are dark in dark mode, as Arc's are (#2156).
struct ShortcutChipStyleTests {
    /// Arc's measured chip: #2D2D2D on its list's #1B1B1B, light keys; Cra's was white with grey keys.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2156"))
    func darkChipsAreDarkAsArcs() {
        let dark = ShortcutChipStyle.style(dark: true)
        #expect(abs(dark.fill.over(27.0 / 255) * 255 - 45) < 3, "Arc's chip, 45 grey over its 27 grey list")
        #expect(abs(dark.edge.over(dark.fill.over(27.0 / 255)) * 255 - 52) < 3, "its edge, drawn over the chip, Arc's 52 grey")
        #expect(dark.keys.white == 1 && dark.keys.alpha > 0.7, "light keys")
    }

    /// Light mode keeps the white chip with grey keys.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2156"))
    func lightChipsStayWhite() {
        let light = ShortcutChipStyle.style(dark: false)
        #expect(light.fill == .init(1, 1) && light.keys == .init(0, 0.6) && light.edge.alpha == 0)
    }
}
