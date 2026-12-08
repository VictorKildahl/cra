import Testing
@testable import CraCore

@Suite struct AppearanceGlyphMotionTests {
    typealias M = AppearanceGlyphMotion

    /// Arc's chosen Auto glyph: the three sparkles shrink and spring back one after another, the big one first, every
    /// 1.5 s, and the twinkle is the same each cycle.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1220"))
    func autosSparklesTwinkleInTurnEveryCycleAndAHalf() {
        let stars = M.stars("auto")
        #expect(stars.count == 3)
        #expect(stars.map(\.start) == stars.map(\.start).sorted(), "they go in turn")
        #expect(stars[0].halfWidth > stars[1].halfWidth && stars[1].halfWidth > stars[2].halfWidth, "the big one first")
        // Before the first start and between twinkles every star is its own size.
        #expect(stars.allSatisfy { M.scale($0, at: 0) == 1 && M.scale($0, at: M.firstStart) == 1 })
        for star in stars {
            let smallestAt = M.firstStart + star.start + M.shrink + M.hold / 2
            #expect(abs(M.scale(star, at: smallestAt) - star.smallest) < 1e-9)
            #expect(abs(M.scale(star, at: smallestAt + M.period) - star.smallest) < 1e-9, "the same a cycle later")
            #expect(star.smallest > 0.3 && star.smallest < 0.7, "they shrink, not vanish")
            let back = M.firstStart + star.start + M.shrink + M.hold + M.grow
            #expect(M.scale(star, at: back) == 1 && M.scale(star, at: back + 0.2) == 1, "and settle at their size")
        }
        // Only the big one is small when it is smallest: the next hasn't started.
        let bigSmallest = M.firstStart + M.shrink
        #expect(M.scale(stars[0], at: bigSmallest) < 0.6 && M.scale(stars[2], at: bigSmallest) == 1)
    }

    /// Coming back, a star goes a little past its size before it settles, as Arc's do (about 3 % over), and never
    /// further than 6 %.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1220"))
    func aStarSpringsBackALittlePastItsSize() {
        let star = M.stars("auto")[0]
        let grown = stride(from: 0.0, through: 1.5, by: 0.005).map { M.scale(star, at: $0) }
        let most = grown.max() ?? 0
        #expect(most > 1.01 && most < 1.06)
    }

    /// Arc's chosen Dark glyph: only the moon's two stars twinkle, the one at the right first, and they all but vanish.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1220"))
    func darksMoonStaysAndItsStarsTwinkle() {
        let stars = M.stars("dark")
        #expect(stars.count == 2)
        #expect(stars[0].centreX > stars[1].centreX && stars[0].start < stars[1].start)
        #expect(stars.allSatisfy { $0.smallest <= 0.2 })
        #expect(M.stars("light").isEmpty)
    }

    /// Arc's chosen Light glyph: the sun turns clockwise at a steady 45° a second, one ray to the next each second.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1220"))
    func theSunTurnsARayASecond() {
        #expect(M.sunAngle(at: 0) == 0)
        #expect(M.sunAngle(at: 1) == 45)
        #expect(M.sunAngle(at: 2.5) == 112.5)
        #expect(M.sunAngle(at: 8) == 0, "a full turn in 8 s")
        #expect(M.sunAngle(at: -1) == 0)
    }

    /// Arc's Auto sparkles have the big star at the lower left; macOS 26's symbol has it at the lower right, so Cra
    /// flips that one glyph, and the stars are where they sit on the flipped symbol.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1220"))
    func autosSparklesFaceAsArcs() {
        #expect(M.mirrored("auto") && !M.mirrored("light") && !M.mirrored("dark"))
        let big = M.stars("auto")[0], next = M.stars("auto")[1]
        #expect(big.centreX < 0.5 && big.centreY > 0.5, "the big star at the lower left")
        #expect(next.centreX > big.centreX && next.centreY < big.centreY, "the next to its upper right")
    }
}
