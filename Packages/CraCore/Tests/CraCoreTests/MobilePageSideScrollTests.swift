import CoreGraphics
import CraCore
import Testing

/// A page's side scroll insets (`MobileSideInsets.pageScroll`). The page's view always spans the
/// window, so a side inset is room to slide the page sideways by that much.
struct MobilePageSideScrollTests {
    /// The closed iPhone Duo held upright: its status column is a right safe area of 84 points. As
    /// scroll room it let every page slide sideways under a swipe up and a little to the side.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1232")) func theClosedDuoGivesPagesNoRoomToSlideSideways() {
        let closed = CGSize(width: 466, height: 678)
        #expect(MobileSideInsets.pageScroll(size: closed, safeLeft: 0, safeRight: 84) == (0, 0))
        #expect(MobileSideInsets.pageScroll(size: closed, safeLeft: 84, safeRight: 0) == (0, 0))
    }

    /// A landscape iPhone keeps the notch's sides as they were.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1232")) func landscapeKeepsTheNotchSides() {
        let landscape = CGSize(width: 874, height: 402)
        #expect(MobileSideInsets.pageScroll(size: landscape, safeLeft: 62, safeRight: 62) == (62, 62))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1232")) func anUprightIPhoneHasNone() {
        #expect(MobileSideInsets.pageScroll(size: CGSize(width: 402, height: 874), safeLeft: 0, safeRight: 0) == (0, 0))
    }

    /// The open iPhone Duo as it is held, its inner screen wider than tall with the status column standing down
    /// one side (69 points). Kept as scroll room, the column let a light swipe slide every page over by its width
    /// and leave it there; the page is laid out beside the column's rail (#1682), so it has none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1734")) func theOpenDuoGivesPagesNoRoomToSlideSideways() {
        let open = CGSize(width: 951, height: 669)
        #expect(MobileSideInsets.pageScroll(size: open, safeLeft: 0, safeRight: 69) == (0, 0))
        #expect(MobileSideInsets.pageScroll(size: open, safeLeft: 69, safeRight: 0) == (0, 0))
    }
}
