import CoreGraphics
import CraCore
import Testing

/// The iPhone Duo's rail (`MobileSideRail`, #1682): Cra's controls beside the status column, the
/// page laid out on the rest, so the column's camera and clock no longer cover the page's top.
struct MobileSideRailTests {
    static let closed = CGSize(width: 466, height: 678)
    static let open = CGSize(width: 951, height: 669)

    /// Closed and upright, the column is an 84 pt right safe area: the rail is that wide, on the right.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func theClosedDuoUprightHasARailOnTheColumnSide() {
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 0, safeRight: 84) == .init(edge: .right, width: 84))
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 84, safeRight: 0) == .init(edge: .left, width: 84))
    }

    /// Open, the column is a 69 pt right safe area at the top of the inner screen: a rail there too.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func theOpenDuoHasARailOnTheColumnSide() {
        #expect(MobileSideRail.rail(size: Self.open, safeLeft: 0, safeRight: 69) == .init(edge: .right, width: 69))
    }

    /// On its side the closed Duo keeps the bar, its buttons clear of the camera (#1230); an iPhone,
    /// upright or on its side, and an iPad keep the bar as they were.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func everythingElseKeepsTheBottomBar() {
        #expect(MobileSideRail.rail(size: CGSize(width: 678, height: 466), safeLeft: 0, safeRight: 84) == nil)
        #expect(MobileSideRail.rail(size: CGSize(width: 402, height: 874), safeLeft: 0, safeRight: 0) == nil)
        #expect(MobileSideRail.rail(size: CGSize(width: 874, height: 402), safeLeft: 62, safeRight: 62) == nil)
        #expect(MobileSideRail.rail(size: CGSize(width: 1032, height: 1376), safeLeft: 0, safeRight: 0) == nil)
        // A sliver is not a column.
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 0, safeRight: 20) == nil)
    }

    /// The page has the window less the rail, top to bottom: nothing of it lies under the column,
    /// and no bar takes its bottom.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func thePageHasTheRestOfTheWindow() {
        let right = MobileSideRail.frames(in: Self.closed, rail: .init(edge: .right, width: 84), safeBottom: 21)
        #expect(right.rail == CGRect(x: 382, y: 0, width: 84, height: 678))
        #expect(right.page == CGRect(x: 0, y: 0, width: 382, height: 678))
        let left = MobileSideRail.frames(in: Self.closed, rail: .init(edge: .left, width: 84), safeBottom: 21)
        #expect(left.rail == CGRect(x: 0, y: 0, width: 84, height: 678))
        #expect(left.page == CGRect(x: 84, y: 0, width: 382, height: 678))
    }

    /// The buttons stand down the rail's middle, tabs over the pill over the menu, the menu as
    /// high above the screen's edge as on the bar, all inside the rail and below the column's
    /// clock at its top.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func theButtonsStandInTheRail() {
        for (size, width) in [(Self.closed, CGFloat(84)), (Self.open, 69)] {
            let frames = MobileSideRail.frames(in: size, rail: .init(edge: .right, width: width), safeBottom: 21)
            let bar = MobileBottomBar.frames(in: size, safeBottom: 21)
            #expect(frames.menu.midY == bar.menu.midY)
            #expect(frames.menu.size == bar.menu.size)
            #expect(frames.tabs.size == bar.tabs.size)
            #expect(frames.pill.size == CGSize(width: MobileBottomBar.pillSize.height, height: MobileBottomBar.pillSize.width))
            for button in [frames.tabs, frames.pill, frames.menu] {
                #expect(button.midX == frames.rail.midX)
                #expect(frames.rail.contains(button))
                #expect(button.minY > size.height / 2)
            }
            #expect(frames.tabs.maxY + MobileSideRail.buttonGap == frames.pill.minY)
            #expect(frames.pill.maxY + MobileSideRail.buttonGap == frames.menu.minY)
        }
    }

    /// With a rail the page's own view is already clear of the column: it gets no sideways scroll
    /// room for it, open as well as closed. Open, it had the column's 69 pt to slide into.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func aRailedPageHasNoSideScrollRoom() {
        #expect(MobileSideInsets.pageScroll(size: Self.open, safeLeft: 0, safeRight: 69) == (0, 0))
        #expect(MobileSideInsets.pageScroll(size: Self.closed, safeLeft: 0, safeRight: 84) == (0, 0))
        // On its side the closed Duo keeps its bar and the camera's side.
        #expect(MobileSideInsets.pageScroll(size: CGSize(width: 678, height: 466), safeLeft: 0, safeRight: 84) == (0, 84))
    }

    /// With a rail the Duo's column (no top safe area) stands on it, so the clock's ink is the rail's: dark on a light
    /// rail (a light page's bottom, whatever its header), light on a dark or incognito one. Over the home or the tab row
    /// there is no page beside the rail, and where the time stands over the page's top (a top safe area) the page's
    /// band decides: the app's own rule.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func theStatusTextTakesTheRailsInk() {
        #expect(MobileSideRail.lightStatusText(safeTop: 0, overPage: true, pageIsLight: true, incognito: false) == false)
        #expect(MobileSideRail.lightStatusText(safeTop: 0, overPage: true, pageIsLight: false, incognito: false) == true)
        #expect(MobileSideRail.lightStatusText(safeTop: 0, overPage: true, pageIsLight: true, incognito: true) == true)
        #expect(MobileSideRail.lightStatusText(safeTop: 0, overPage: false, pageIsLight: true, incognito: false) == nil)
        #expect(MobileSideRail.lightStatusText(safeTop: 62, overPage: true, pageIsLight: true, incognito: false) == nil)
    }

    /// The rail stands on the page's colour where the bar would read it, not on what lies behind the page: beside a dark
    /// box on a white body it is the box's dark, as the bar over that page is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1682")) func theRailStandsOnThePagesColour() {
        #expect(MobileSideRail.baseFill(underBar: "#212529", darkMode: false) == "#212529")
        #expect(MobileSideRail.baseFill(underBar: nil, darkMode: false) == "#FFFFFF")
        #expect(MobileSideRail.baseFill(underBar: nil, darkMode: true) == "#000000")
    }
}
