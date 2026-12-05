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
}
