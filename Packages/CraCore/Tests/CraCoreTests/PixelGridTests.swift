import CoreGraphics
import CraCore
import Testing

/// Favicons in favorite tiles on whole device pixels, at the tile's middle (#1763).
struct PixelGridTests {
    /// giladgd's 1x captures: Arc's tile spans 6.5–57.5 px with its 16 px icon at 24–40, on the middle; Cra's spans
    /// 6.8–56.6 and its icon sat at 23, floored. Centred there the icon starts at 23.7: it goes to 24, not 23.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1763"))
    func aCentredIconGoesToTheNearestPixelNotDown() {
        let tileMidX = (6.8 + 56.6) / 2.0
        let centred = CGRect(x: tileMidX - 8, y: 108.6, width: 16, height: 16)
        let at1x = PixelGrid.snapped(centred, scale: 1)
        #expect(at1x.minX == 24 && at1x.minY == 109 && at1x.width == 16 && at1x.height == 16)
        // On a Retina display half points are pixels.
        let at2x = PixelGrid.snapped(centred, scale: 2)
        #expect(at2x.minX == 23.5 && at2x.minY == 108.5)
        // Already on the grid: unchanged.
        #expect(PixelGrid.snapped(CGRect(x: 24, y: 10, width: 16, height: 16), scale: 1) == CGRect(x: 24, y: 10, width: 16, height: 16))
    }
}
