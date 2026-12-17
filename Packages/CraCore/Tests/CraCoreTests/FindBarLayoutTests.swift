import CoreGraphics
import CraCore
import Testing

struct FindBarLayoutTests {
    /// giladgd's pictures of Arc's bar: 300 × 32 pt, the ✕'s square as far from the top and bottom as from the edge.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1812"))
    func theBarIsArcs32PointsWithEvenPadding() {
        #expect(FindBarLayout.size == CGSize(width: 300, height: 32))
        let close = FindBarLayout.buttonFrames(in: FindBarLayout.size, arrows: false).close
        #expect(close == CGRect(x: 271, y: 3, width: 26, height: 26))
        #expect(close.minY == FindBarLayout.size.height - close.maxY)
        #expect(FindBarLayout.size.width - close.maxX == close.minY)
        #expect(FindBarLayout.placeholder == "Find in page...")
    }

    /// Arc shows the arrows only once its words are found, "NOT FOUND" in their place when they aren't, nothing for
    /// an empty field. Cra showed ▲ ▼ chevrons whatever was typed.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1812"))
    func theArrowsShowOnlyWithMatches() {
        #expect(FindBarLayout.trailing(query: "", matches: nil, active: 0) == .nothing)
        #expect(FindBarLayout.trailing(query: "", matches: 3, active: 1) == .nothing)
        #expect(FindBarLayout.trailing(query: "cra", matches: nil, active: 0) == .nothing)
        #expect(FindBarLayout.trailing(query: "craa", matches: 0, active: 0) == .notFound)
        #expect(FindBarLayout.trailing(query: "cra", matches: 27, active: 1) == .matches("1/27"))
        #expect(FindBarLayout.trailing(query: "cra", matches: 27, active: 0) == .matches("1/27"))
        #expect(!FindBarLayout.Trailing.notFound.showsArrows && !FindBarLayout.Trailing.nothing.showsArrows)
        #expect(FindBarLayout.Trailing.matches("1/2").showsArrows)
        #expect(FindBarLayout.notFound == "NOT FOUND")
    }

    /// Arc's ↑ ↓ keys step through the matches as its arrows do; the caret stays put. Cra's moved the caret.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1812"))
    func upAndDownKeysStepThroughTheMatches() {
        #expect(FindBarLayout.step(for: .up) == false)
        #expect(FindBarLayout.step(for: .down) == true)
        #expect(FindBarLayout.step(for: .other) == nil)
    }

    /// Measured: ↑ centred at 226, ↓ at 252 and the ✕ at 283.5 in Arc's 300 pt bar; "1/27" ends 8 pt before ↑'s square
    /// and "NOT FOUND" about 8 pt before the ✕'s.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1812"))
    func theArrowsSitAGapBeforeTheClose() {
        let f = FindBarLayout.buttonFrames(in: FindBarLayout.size, arrows: true)
        #expect(f.down?.midX == 252 && f.up?.midX == 226 && f.close.midX == 284)
        #expect(f.down.map { f.close.minX - $0.maxX } == 6)
        #expect(f.up?.maxX == f.down?.minX)
        #expect([f.close, f.down!, f.up!].allSatisfy { $0.midY == 16 })
        #expect(FindBarLayout.textTrailingEdge(in: FindBarLayout.size, arrows: true) == 205)
        #expect(FindBarLayout.textTrailingEdge(in: FindBarLayout.size, arrows: false) == 263)
    }
}
