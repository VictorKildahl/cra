import CoreGraphics
import CraCore
import Testing

/// A view moved from under a resting pointer has no hover shade; one moved under it has (#1546).
struct PointerInsideTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1546"))
    func theShadeFollowsWhereThePointerIs() {
        let button = CGRect(x: 0, y: 0, width: 32, height: 32)
        #expect(PointerInside.hovered(pointer: CGPoint(x: 16, y: 16), rect: button, shown: true, appActive: true, needsActiveApp: false))
        // The sidebar slid the button 300 pt away: the pointer, still where it was, is now outside it.
        #expect(!PointerInside.hovered(pointer: CGPoint(x: 316, y: 16), rect: button, shown: true, appActive: true, needsActiveApp: false))
        // Hidden or in a window off screen: no shade.
        #expect(!PointerInside.hovered(pointer: CGPoint(x: 16, y: 16), rect: button, shown: false, appActive: true, needsActiveApp: false))
        #expect(!PointerInside.hovered(pointer: .zero, rect: .zero, shown: true, appActive: true, needsActiveApp: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1546"))
    func aLibraryRowsShadeWaitsForCraToBeActive() {
        let row = CGRect(x: 0, y: 0, width: 300, height: 44)
        let p = CGPoint(x: 10, y: 10)
        #expect(!PointerInside.hovered(pointer: p, rect: row, shown: true, appActive: false, needsActiveApp: true))
        #expect(PointerInside.hovered(pointer: p, rect: row, shown: true, appActive: true, needsActiveApp: true))
        #expect(PointerInside.hovered(pointer: p, rect: row, shown: true, appActive: false, needsActiveApp: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1546"))
    func aVisibleRectAsBigAsTheWindowStillEndsAtTheView() {
        // A Library rail tile 97×72 whose visible rect AppKit gives as the 1100×520 window, from its own origin.
        let tile = CGRect(x: 0, y: 0, width: 97, height: 72)
        let window = CGRect(x: -7, y: -44, width: 1100, height: 520)
        let rect = PointerInside.hoverRect(bounds: tile, visible: window)
        #expect(rect == tile)
        #expect(!PointerInside.hovered(pointer: CGPoint(x: 142, y: 10), rect: rect, shown: true, appActive: true, needsActiveApp: false))
        // Half scrolled out of its list: only the half that shows.
        #expect(PointerInside.hoverRect(bounds: tile, visible: CGRect(x: 0, y: 36, width: 97, height: 36)).height == 36)
    }
}
