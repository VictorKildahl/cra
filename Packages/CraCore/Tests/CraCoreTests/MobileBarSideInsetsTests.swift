import CoreGraphics
import Testing
import CraCore

/// The bar's buttons on a phone turned on its side.
struct MobileBarSideInsetsTests {
    /// The closed iPhone Duo turned clockwise: its camera ends up in the bottom-right corner and
    /// iOS reports an 84 pt band down the right side.
    let duoClockwise = CGSize(width: 678, height: 466)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1230")) func theClosedDuoOnItsSideKeepsThePageMenuClearOfTheCamera() {
        let sides = MobileBottomBar.sideInsets(size: duoClockwise, safeLeft: 0, safeRight: 84)
        let frames = MobileBottomBar.frames(in: duoClockwise, safeBottom: 21, sides: sides)
        // The ⌃ stood at 620...655, under the camera's band from 594.
        #expect(frames.menu.maxX <= duoClockwise.width - 84)
        #expect(frames.menu.midX == duoClockwise.width - 84 - MobileBottomBar.sideButtonCenterInset)
        #expect(frames.tabs.midX == MobileBottomBar.sideButtonCenterInset)
        // The pill stays midway between the buttons.
        #expect(abs((frames.pill.midX - frames.tabs.midX) - (frames.menu.midX - frames.pill.midX)) < 0.5)
        // The bar's slab itself still runs edge to edge.
        #expect(frames.bar.minX == 0 && frames.bar.width == duoClockwise.width)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1230")) func turnedTheOtherWayTheTabButtonKeepsClearOfTheColumn() {
        let sides = MobileBottomBar.sideInsets(size: duoClockwise, safeLeft: 84, safeRight: 0)
        let frames = MobileBottomBar.frames(in: duoClockwise, safeBottom: 21, sides: sides)
        #expect(frames.tabs.minX >= 84)
        #expect(frames.menu.midX == duoClockwise.width - MobileBottomBar.sideButtonCenterInset)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1230")) func theFlickAndPullZonesFollowTheButtons() {
        let sides = MobileBottomBar.sideInsets(size: duoClockwise, safeLeft: 84, safeRight: 0)
        let frames = MobileBottomBar.frames(in: duoClockwise, safeBottom: 21, sides: sides)
        let previous = MobileBottomBar.previousTabZone(in: duoClockwise, safeBottom: 21, sides: sides)
        let pull = MobileBottomBar.searchPullZone(in: duoClockwise, safeBottom: 21, sides: sides)
        #expect(previous.contains(CGPoint(x: frames.tabs.midX, y: frames.tabs.midY)))
        #expect(previous.maxX < frames.pill.minX)
        #expect(pull.contains(CGPoint(x: frames.pill.midX, y: frames.pill.midY)))
    }

    /// An iPhone on its side reports its Dynamic Island's band on both sides, at mid-height and
    /// clear of the bar: its buttons keep Arc Search's places.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1230")) func anIPhoneOnItsSideKeepsTheBarAsItIs() {
        let size = CGSize(width: 874, height: 402)
        #expect(MobileBottomBar.sideInsets(size: size, safeLeft: 62, safeRight: 62) == (0, 0))
        #expect(MobileBottomBar.frames(in: size, safeBottom: 21, sides: (0, 0)) == MobileBottomBar.frames(in: size, safeBottom: 21))
    }

    /// Open, the Duo's inner screen is wider than tall too, with its status column down the right, at the top and
    /// clear of the bar: its buttons stay centred, in the open screen's 540 pt band (#866). Before, they took the
    /// column as a camera band and sat 40 pt left of the middle (seen on a real iPhone Duo, 4 Dec 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1230")) func theOpenDuoKeepsItsButtonsCentred() {
        let open = CGSize(width: 951, height: 669)
        #expect(MobileBottomBar.sideInsets(size: open, safeLeft: 0, safeRight: 69) == (0, 0))
        #expect(MobileBottomBar.sideInsets(size: open, safeLeft: 69, safeRight: 0) == (0, 0))
    }

    /// Upright, the closed Duo's column stands above the bar, which keeps its places.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1230")) func uprightTheBarIgnoresTheColumn() {
        #expect(MobileBottomBar.sideInsets(size: CGSize(width: 466, height: 678), safeLeft: 0, safeRight: 84) == (0, 0))
    }
}
