import CoreGraphics
import Testing
@testable import CraCore

@Suite struct SiteControlsGlyphTests {
    @Test(arguments: [18.0, 36.0])
    func boostingPreservesTheOuterCorners(side: Double) {
        let outline = SiteControlsGlyph.outline(side: side)
        let filled = SiteControlsGlyph.filledOutline(side: side)
        // Sample both sides of the outer edge along the diagonal.
        for inset in [2.35, 2.45] {
            let d = inset * side / SiteControlsGlyph.box
            let point = CGPoint(x: d, y: d)
            #expect(filled.contains(point) == outline.contains(point))
        }
    }

    /// Arc's site controls glyph fills 16 of its 18 pt and is square; SF's slider.horizontal.2.square, which Cra drew,
    /// is 14 × 15 pt of ink.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func theGlyphIsASixteenPointSquare() {
        let ink = SiteControlsGlyph.outline(side: 18).boundingBoxOfPath
        #expect(abs(ink.minX - 1.05) < 0.1 && abs(ink.maxX - 16.95) < 0.1)
        #expect(abs(ink.minY - 1.05) < 0.1 && abs(ink.maxY - 16.95) < 0.1)
    }

    /// A squircle: its sides curve all the way round (Arc's ink is 0.3 pt further in at 4.4 pt from the middle than at
    /// the middle), and its corners are cut well inside a rounded rectangle's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func theOutlineIsASquircle() {
        let p = SiteControlsGlyph.outline(side: 18)
        #expect(p.contains(CGPoint(x: 1.2, y: 9)))
        #expect(!p.contains(CGPoint(x: 1.2, y: 4.6)))
        #expect(p.contains(CGPoint(x: 1.5, y: 4.6)))
        // Arc's ink starts 3.65 pt in on the row 1.5 pt down.
        #expect(!p.contains(CGPoint(x: 3.3, y: 1.5)))
        #expect(p.contains(CGPoint(x: 4.0, y: 1.5)))
    }

    /// Two sliders 4.2 pt apart, the top one's ring knob right of the middle and the bottom one's left, each knob a ring
    /// the track doesn't cross.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func twoSlidersWithRingKnobs() {
        let p = SiteControlsGlyph.outline(side: 18)
        for (y, knob) in [(6.9, 10.25), (11.1, 7.75)] {
            #expect(p.contains(CGPoint(x: 5.2, y: y)) && p.contains(CGPoint(x: 12.8, y: y)))
            #expect(!p.contains(CGPoint(x: 4.6, y: y)) && !p.contains(CGPoint(x: 13.4, y: y)))
            #expect(!p.contains(CGPoint(x: knob, y: y)), "the knob's hole")
            #expect(p.contains(CGPoint(x: knob, y: y - 1.4)) && p.contains(CGPoint(x: knob, y: y + 1.4)), "the ring")
        }
        #expect(!p.contains(CGPoint(x: 9, y: 9)))
        #expect(!p.contains(CGPoint(x: 9, y: 4.0)))
    }

    /// It scales with the box: the toolbar's or a bigger button's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1742"))
    func itScales() {
        let ink = SiteControlsGlyph.outline(side: 36).boundingBoxOfPath
        #expect(abs(ink.minX - 2.1) < 0.2 && abs(ink.maxX - 33.9) < 0.2)
    }
}
