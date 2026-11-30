import Foundation
import Testing
@testable import CraCore

/// Arc's Previews card is light in Light mode and dark in Dark mode (GitHub #992); Cra's stayed dark.
struct FavoritePreviewTonesTests {
    private func rgb255(_ i: FavoritePreviewTones.Ink) -> [Int] { [i.rgb.r, i.rgb.g, i.rgb.b].map { Int(($0 * 255).rounded()) } }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/992"))
    func lightModeIsArcsLightCard() {
        let t = FavoritePreviewTones(dark: false)
        #expect(rgb255(t.fill) == [250, 249, 242] && t.fill.alpha == 1, "Arc's warm white card")
        #expect(rgb255(t.line) == [233, 232, 225], "hour lines")
        #expect(rgb255(t.now) == [104, 85, 14], "the olive now-line, not the cream one that vanishes on white")
        #expect(rgb255(t.gear) == [228, 228, 228] && rgb255(t.plus) == [255, 255, 255] && rgb255(t.plusRing) == [207, 207, 206])
        #expect(rgb255(t.glyph) == [35, 35, 35], "dark glyphs on the light buttons")
        // The hour labels at black 50 % on the card read 125,125,121, Arc's darkest label pixel 132,132,128.
        #expect(rgb255(t.secondary) == [0, 0, 0] && t.secondary.alpha == 0.5)
        #expect(rgb255(t.text) == [0, 0, 0], "text is dark on the light card")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/992"))
    func darkModeKeepsTheCardAsItWas() {
        let t = FavoritePreviewTones(dark: true)
        #expect(rgb255(t.fill) == [25, 24, 23] && rgb255(t.edge) == [63, 62, 60])
        #expect(rgb255(t.text) == [255, 255, 255] && t.text.alpha == 0.9 && t.secondary.alpha == 0.5 && t.line.alpha == 0.08)
        #expect(rgb255(t.now) == [255, 240, 199], "the cream now-line")
        #expect(t.gear.alpha == 0.24 && rgb255(t.plus) == [36, 36, 36] && t.plusRing.alpha == 0.14 && t.buttonShadow == 0.35)
        #expect(t.eventTime.alpha == 0.6 && t.muted.alpha == 0.78)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/992"))
    func everyInkDiffersBetweenTheAppearances() {
        let l = FavoritePreviewTones(dark: false), d = FavoritePreviewTones(dark: true)
        let pairs: [(FavoritePreviewTones.Ink, FavoritePreviewTones.Ink)] = [(l.fill, d.fill), (l.edge, d.edge), (l.line, d.line), (l.text, d.text),
            (l.secondary, d.secondary), (l.hover, d.hover), (l.now, d.now), (l.muted, d.muted), (l.event, d.event), (l.eventTime, d.eventTime),
            (l.gear, d.gear), (l.plus, d.plus), (l.plusRing, d.plusRing), (l.glyph, d.glyph)]
        #expect(pairs.allSatisfy { $0.0 != $0.1 }, "no colour of the dark card is left in the light one")
    }
}
