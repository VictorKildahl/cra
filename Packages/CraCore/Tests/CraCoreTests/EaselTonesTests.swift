import Foundation
import Testing
@testable import CraCore

/// An Easel is light in Light appearance and dark in Dark, as Arc's (GitHub #1042); Cra's stayed dark.
struct EaselTonesTests {
    private func rgb255(_ i: EaselTones.Ink) -> [Int] { [i.r, i.g, i.b].map { Int(($0 * 255).rounded()) } }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1042"))
    func lightIsArcsWhiteEasel() {
        let t = EaselTones(dark: false)
        #expect(rgb255(t.canvas) == [255, 255, 255] && t.canvas.alpha == 1, "a flat white canvas, no veiled backdrop")
        #expect(rgb255(t.ink) == [0, 0, 0], "black text (Arc's TextColor)")
        #expect(t.barColor == "#FFFFFF", "a light toolbar above it")
        #expect(rgb255(t.toolBar) == [255, 255, 255] && rgb255(t.toolGlyph) == [95, 88, 128], "Arc's FloatingElementBackground and ToolbarIcon")
        #expect(rgb255(t.toolHover) == [240, 241, 243] && rgb255(t.toolPicked) == [227, 230, 231])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1042"))
    func darkKeepsTheEaselAsItWas() {
        let t = EaselTones(dark: true)
        #expect(rgb255(t.canvas) == [0, 0, 0] && t.canvas.alpha == 0.5, "the backdrop under a 50 % veil")
        #expect(t.barColor == "#1E1E1E" && rgb255(t.peekCanvas) == [11, 11, 11])
        #expect(rgb255(t.ink) == [255, 255, 255] && t.ink.alpha == 0.92)
        #expect(rgb255(t.toolBar) == [15, 13, 0] && t.toolPicked.alpha == 0.22 && t.toolHover.alpha == 0.145 && t.toolLine.alpha == 0.1)
    }
}
