import CoreGraphics
import CraCore
import Testing

/// A see-through window leaves its behind-window blur out under the page cards, which hide it, so a playing video
/// no longer makes the window server rebuild the blur under the page every frame (#1402).
struct BackdropCutoutTests {
    let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
    /// A docked sidebar's card with Arc's 10 pt margin and its 6 pt round.
    let card = BackdropCutout.Fill(frame: CGRect(x: 250, y: 10, width: 940, height: 740), cornerRadius: 6, opaque: true)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1402"))
    func aPageCardsFillIsCutOutInsideItsRoundedCorners() {
        let holes = BackdropCutout.holes(fills: [card], bounds: window, moving: false)
        #expect(holes == [CGRect(x: 256, y: 16, width: 928, height: 728)])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1402"))
    func whatLetsTheBackdropThroughKeepsTheBlur() {
        // Arc's translucent card with no page, or a page of Cra's own that is see-through (an Easel).
        var see = card
        see.opaque = false
        #expect(BackdropCutout.holes(fills: [see], bounds: window, moving: false).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1402"))
    func movingCardsKeepTheWholeBlur() {
        // A hole that trailed its card through a sidebar slide would show the desktop sharp for a frame.
        #expect(BackdropCutout.holes(fills: [card], bounds: window, moving: true).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1402"))
    func withoutAHoleTheBlurCoversTheWindow() {
        #expect(BackdropCutout.strips(bounds: window, holes: []) == [window])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1402"))
    func theStripsCoverEverythingButTheHoles() {
        let hole = CGRect(x: 256, y: 16, width: 928, height: 728)
        let strips = BackdropCutout.strips(bounds: window, holes: [hole])
        #expect(strips == [
            CGRect(x: 0, y: 0, width: 1200, height: 16),
            CGRect(x: 0, y: 16, width: 256, height: 728),
            CGRect(x: 1184, y: 16, width: 16, height: 728),
            CGRect(x: 0, y: 744, width: 1200, height: 56),
        ])
        expectTiles(window, minus: [hole], with: strips)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1402"))
    func aSplitKeepsTheBlurInTheGapBetweenItsCards() {
        let left = CGRect(x: 256, y: 16, width: 450, height: 728)
        let right = CGRect(x: 724, y: 16, width: 460, height: 700)
        let strips = BackdropCutout.strips(bounds: window, holes: [left, right])
        #expect(strips.contains(CGRect(x: 706, y: 16, width: 18, height: 700)))
        expectTiles(window, minus: [left, right], with: strips)
    }

    /// Every point of `bounds` outside the holes lies in exactly one strip, and no strip reaches into a hole.
    private func expectTiles(_ bounds: CGRect, minus holes: [CGRect], with strips: [CGRect]) {
        let area = strips.reduce(0) { $0 + $1.width * $1.height }
        let holeArea = holes.reduce(0) { $0 + $1.width * $1.height }
        #expect(area == bounds.width * bounds.height - holeArea)
        for s in strips {
            #expect(bounds.contains(s))
            for h in holes { #expect(s.intersection(h).isEmpty || s.intersection(h).width == 0 || s.intersection(h).height == 0) }
        }
        for (i, a) in strips.enumerated() {
            for b in strips[(i + 1)...] {
                let o = a.intersection(b)
                #expect(o.isNull || o.width == 0 || o.height == 0)
            }
        }
    }
}
