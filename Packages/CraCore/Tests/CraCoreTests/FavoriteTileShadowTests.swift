import CoreGraphics
import Foundation
import Testing
@testable import CraCore

/// The open favorite's soft shadow, as Arc draws it (GitHub #1237, measured 5 Dec 2026 from a 2x capture of Arc).
struct FavoriteTileShadowTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1237"))
    func theOpenTileCastsArcsSoftShadow() throws {
        let shadow = try #require(FavoriteTileShadow.arc(selected: true))
        // Arc darkens what's under the tile most (~5 %), then beside it (~3.5 %), least above (~2 %): a faint black
        // shadow, a few points wide, falling a little below the tile. A Core Animation layer at these values shows
        // 14, 10 and 6 (of 255) on screen on white at 2x, fading out within 7 px, where Arc's capture shows 13, 9 and 5.
        #expect(shadow == FavoriteTileShadow(opacity: 0.1, radius: 2, offsetDown: 1))
        #expect(shadow.offsetDown > 0, "below the tile, not above it")
        #expect(shadow.opacity <= 0.15, "soft: a flat outline with a hard shadow isn't Arc's either")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1237"))
    func tilesThatArentOpenCastNone() {
        // Arc's GitHub tile beside the open one ends sharply at its fill.
        #expect(FavoriteTileShadow.arc(selected: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1237"))
    func theShadowNeverShowsUnderTheTile() {
        // The open tile's fill is translucent: a shadow under it greyed the fill (#F9F9F9 drew as #EDEDED).
        let tile = CGRect(x: 0, y: 0, width: 152, height: 47)
        let area = FavoriteTileShadow.area(tile: tile, corner: 13)
        for inside in [CGPoint(x: 76, y: 23.5), CGPoint(x: 3, y: 23.5), CGPoint(x: 76, y: 1), CGPoint(x: 140, y: 46)] {
            #expect(!area.contains(inside, using: .evenOdd), "under the tile at \(inside)")
        }
        // Past every edge, and in the corners the rounding leaves, it shows.
        for outside in [CGPoint(x: 76, y: 48.5), CGPoint(x: 76, y: -1.5), CGPoint(x: -1.5, y: 23.5), CGPoint(x: 153.5, y: 23.5),
                        CGPoint(x: 0.5, y: 0.5), CGPoint(x: 151.5, y: 46.5)] {
            #expect(area.contains(outside, using: .evenOdd), "beside the tile at \(outside)")
        }
        // Far enough out for the whole blur (2 pt radius, 1 pt down).
        #expect(area.contains(CGPoint(x: 76, y: 47 + 10), using: .evenOdd))
    }

    /// Arc 1.177's tile is a continuous 12 pt outline (PR #1690): the shadow is cut by whatever outline the tile draws,
    /// so the fill, rim and shadow meet on the same curve.
    @Test func theShadowFollowsTheTilesOwnOutline() {
        let tile = CGRect(x: 0, y: 0, width: 152, height: 47)
        let outline = CGPath(ellipseIn: tile, transform: nil)
        let area = FavoriteTileShadow.area(tile: tile, outline: outline)
        #expect(!area.contains(CGPoint(x: 76, y: 23.5), using: .evenOdd), "under the tile")
        // Inside the rectangle but outside this outline: the shadow shows there, as it would past a rounder corner.
        #expect(area.contains(CGPoint(x: 4, y: 4), using: .evenOdd), "past the outline's corner")
        #expect(area.contains(CGPoint(x: 76, y: 47 + 10), using: .evenOdd), "the whole blur below")
    }
}
