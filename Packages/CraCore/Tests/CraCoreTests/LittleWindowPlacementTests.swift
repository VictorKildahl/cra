import CraCore
import CoreGraphics
import Testing

/// A new Little Window opens in the middle of its screen, a step down and right for each other one on screen (#1871).
struct LittleWindowPlacementTests {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)

    @Test(.bug("https://github.com/crabrowser/cra/issues/1871"))
    func peeksAndWindowsOutOfSightDontPushItOffTheMiddle() {
        let others = [LittleWindowPlacement.Other(isPeek: true, isShown: true),
                      LittleWindowPlacement.Other(isPeek: true, isShown: false),
                      LittleWindowPlacement.Other(isPeek: false, isShown: false)]
        #expect(LittleWindowPlacement.cascade(others) == 0)
        let f = LittleWindowPlacement.frame(size: CGSize(width: 900, height: 600), screen: screen, cascade: 0)
        #expect(f.midX == screen.midX)
        #expect(f.midY == screen.midY)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1871"))
    func eachLittleWindowOnScreenStepsTheNextDownAndRight() {
        let others = [LittleWindowPlacement.Other(isPeek: false, isShown: true),
                      LittleWindowPlacement.Other(isPeek: false, isShown: true),
                      LittleWindowPlacement.Other(isPeek: true, isShown: true)]
        #expect(LittleWindowPlacement.cascade(others) == 2)
        let f = LittleWindowPlacement.frame(size: CGSize(width: 900, height: 600), screen: screen, cascade: 2)
        #expect(f.midX == screen.midX + 48)
        #expect(f.midY == screen.midY - 48)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2430"))
    func anySizeThePersonGivesItIsRemembered() {
        let placed = CGSize(width: 1400, height: 900)
        #expect(LittleWindowPlacement.remembers(CGSize(width: 756, height: 944), placed: placed, displaysChanged: false),
                "tiled by macOS or a window manager, no drag of its edge")
        #expect(!LittleWindowPlacement.remembers(placed, placed: placed, displaysChanged: false), "Cra's own size, maybe cut to a small screen")
        #expect(!LittleWindowPlacement.remembers(CGSize(width: 1000, height: 700), placed: placed, displaysChanged: true),
                "made smaller by macOS as its display went away")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1871"))
    func itStaysOnItsScreen() {
        let f = LittleWindowPlacement.frame(size: CGSize(width: 3000, height: 2000), screen: screen, cascade: 0)
        #expect(f.size == CGSize(width: 1472, height: 904))
        #expect(screen.contains(f))
        let far = LittleWindowPlacement.frame(size: CGSize(width: 900, height: 600), screen: screen, cascade: 40)
        #expect(far.maxX == screen.maxX)
        #expect(far.minY == screen.minY)
    }
}
