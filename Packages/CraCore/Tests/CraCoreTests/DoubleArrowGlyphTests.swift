import CraCore
import Foundation
import Testing

/// Arc's double-headed ↻ (giladgd on #942, #1733): Cra's drew the second head 27 % back along arrow.clockwise's stem; Arc's
/// stands on its own a head's width ahead of the arrow's.
struct DoubleArrowGlyphTests {
    @Test("The second head stands apart, ahead of the arrow's own, with no line between them",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func headsStandApart() {
        let g = DoubleArrowGlyph.self
        // The heads' tips: the front one more than half the circle's radius ahead of the back one.
        #expect(abs(g.headGap - 3.615) < 0.001)
        #expect(g.headGap > g.outerRadius / 2)
        // No stroke reaches the front head: it's drawn on its own, with no stem.
        let front = g.frontHead.map { "\($0.x),\($0.y)" }
        for stroke in [g.tail, g.backLowerArm] {
            #expect(!stroke.contains { front.contains("\($0.x),\($0.y)") })
        }
        // The tail leaves the circle at its top, the circle's line through the middle of Arc's 1.523 pt stroke.
        #expect(g.tail[0].x == 0 && abs(g.tail[0].y - 6.2155) < 0.001)
        // The front head's arms are as long as each other: a chevron pointing right.
        #expect(g.frontHead[0].x == g.frontHead[2].x)
        #expect(abs((g.frontHead[0].y - g.frontHead[1].y) - (g.frontHead[1].y - g.frontHead[2].y)) < 0.001)
    }
}
