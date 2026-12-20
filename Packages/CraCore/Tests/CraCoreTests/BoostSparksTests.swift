import CoreGraphics
import CraCore
import Foundation
import Testing

/// Arc's boosted site controls button (#1769): a filled squircle whose sparks twinkle, as @giladgd recorded it.
struct BoostSparksTests {
    /// A Boost of the user's own that is on for the page's site (or a subdomain) lights the button; one turned off, one
    /// for another site or Cra's built-in Boosts don't.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func aBoostOnForTheSiteLightsTheButton() {
        let mine = Boost(host: "example.com")
        var off = Boost(host: "off.com")
        off.enabled = false
        let builtIn = Boost(host: "youtube.com")
        let boosts = [mine, off, builtIn]
        let lit = { (url: String) in BoostSparks.lit(url: url, boosts: boosts, isBuiltIn: { $0 == builtIn.id }) }
        #expect(lit("https://example.com/a"))
        #expect(lit("https://www.example.com/"))
        #expect(lit("https://docs.example.com/"))
        #expect(!lit("https://off.com/"))
        #expect(!lit("https://other.com/"))
        #expect(!lit("https://www.youtube.com/watch"))
        #expect(!lit("cra://settings"))
    }

    /// The three sparks come top left, bottom right, top right, a sine's hump each, and the burst comes back every
    /// 4.08 s: nothing shows between bursts or before the button does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func theSparksTwinkleInArcsOrderAndComeBack() {
        #expect(BoostSparks.scales(at: 0) == [0, 0, 0])
        #expect(BoostSparks.scales(at: -1) == [0, 0, 0])
        let firstPeak = BoostSparks.scales(at: 0.24 + 0.38)
        #expect(abs(firstPeak[0] - 1) < 0.001)
        let at = BoostSparks.scales(at: 0.4)
        #expect(at[0] > 0 && at[1] == 0 && at[2] == 0)
        let later = BoostSparks.scales(at: 0.7)
        #expect(later.allSatisfy { $0 > 0 })
        #expect(BoostSparks.scales(at: 2) == [0, 0, 0])
        #expect(BoostSparks.scales(at: 3.9) == [0, 0, 0])
        #expect(zip(BoostSparks.scales(at: BoostSparks.period + 0.62), firstPeak).allSatisfy { abs($0 - $1) < 0.0001 })
        #expect(BoostSparks.sparks.map(\.start) == [0.24, 0.46, 0.66])
        // Round the glyph's corners, outside the squircle but inside the field's 28 pt button.
        for s in BoostSparks.sparks {
            #expect(s.x < 0 || s.x > SiteControlsGlyph.box || s.y < 1.5 || s.y > SiteControlsGlyph.box)
            #expect(abs(s.x - SiteControlsGlyph.box / 2) + s.radius <= 14 && abs(s.y - SiteControlsGlyph.box / 2) + s.radius <= 14)
        }
    }

    @Test
    func sparksFollowTheTopAndBottomEdgesAndFadeByArea() {
        let middle = SiteControlsGlyph.box / 2
        let edge = SiteControlsGlyph.frameHalf + SiteControlsGlyph.frameStroke / 2
        let sparks = BoostSparks.sparks
        #expect(sparks[1].radius > sparks[0].radius && sparks[0].radius > sparks[2].radius)
        for (index, spark) in sparks.enumerated() {
            #expect(abs(abs(spark.y - middle) - edge) < 0.1)
            #expect((9.5...10).contains(abs(spark.x - middle)))
            // A quarter of the way through the twinkle Arc shows about 70% of the peak ink.
            let scale = BoostSparks.scales(at: spark.start + spark.life / 4)[index]
            #expect((0.6...0.8).contains(scale * scale))
        }
    }

    @Test
    func sparksTurnTogetherThroughoutTheBurst() {
        // Approximate clockwise angles at the three peaks in #1769.
        for (spark, degrees) in zip(BoostSparks.sparks, [41.0, 57, 72]) {
            let peak = spark.start + spark.life / 2
            #expect(abs(BoostSparks.rotation(at: peak) * 180 / .pi - degrees) < 5)
        }
        #expect(BoostSparks.rotation(at: BoostSparks.period) == 0)
    }

    /// The boosted glyph is the squircle filled to its outer edge with the sliders cut out: its middle and a corner of
    /// the fill are ink, a track and a knob's ring are not, and a knob's own middle is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func theBoostedGlyphIsTheSquircleFilledWithItsSlidersCutOut() {
        let path = SiteControlsGlyph.filledOutline(side: 18)
        let m = SiteControlsGlyph.box / 2
        #expect(path.contains(CGPoint(x: m, y: m)))
        #expect(path.contains(CGPoint(x: m - 6.5, y: m - 6)))
        // The left end of the top track, and the top knob's ring.
        #expect(!path.contains(CGPoint(x: m - 3, y: m - SiteControlsGlyph.trackOffset)))
        #expect(!path.contains(CGPoint(x: m + SiteControlsGlyph.knobOffset + SiteControlsGlyph.knobRadius, y: m - SiteControlsGlyph.trackOffset)))
        #expect(path.contains(CGPoint(x: m + SiteControlsGlyph.knobOffset, y: m - SiteControlsGlyph.trackOffset)))
        #expect(!path.contains(CGPoint(x: -0.5, y: m)))
        // A spark is a four-pointed star: its points reach the radius, its sides curve in past the diamond's.
        let star = BoostSparks.star(radius: 2)
        #expect(star.contains(CGPoint(x: 0, y: -1.9)) && star.contains(CGPoint(x: 1.9, y: 0)))
        #expect(!star.contains(CGPoint(x: 0.9, y: 0.9)))
    }
}
