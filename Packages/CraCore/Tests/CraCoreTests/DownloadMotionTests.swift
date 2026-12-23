import CoreGraphics
import CraCore
import Testing

/// How a download moves between the page, the Library button and its list, as on the reporter's recordings of Arc (#1747).
struct DownloadMotionTests {
    /// Typed, or opened from another app: no click to throw it from.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func anAddressThrowsNothing() {
        #expect(DownloadBin.flies(windowVisible: true, onActiveSpace: true, libraryShown: true, openedByAddress: false))
        #expect(!DownloadBin.flies(windowVisible: true, onActiveSpace: true, libraryShown: true, openedByAddress: true))
    }

    /// The glyph goes down with what lands on it, half as far, and both end where they were.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theLandingTakesTheGlyphDownWithIt() {
        #expect(DownloadLanding.times.count == DownloadLanding.offsets.count)
        #expect(DownloadLanding.times.count == DownloadLanding.glyphOffsets.count)
        #expect(DownloadLanding.offsets.max() == 12 && DownloadLanding.glyphOffsets.max() == 6)
        #expect(DownloadLanding.offsets.last == 0 && DownloadLanding.glyphOffsets.first == 0 && DownloadLanding.glyphOffsets.last == 0)
        #expect(DownloadLanding.duration == 0.4 && DownloadLanding.fade == 0.15)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theFileTucksIntoTheGlyphAfterHalfAMinute() {
        #expect(DownloadTuck.after == 30)
        #expect(DownloadTuck.duration == 0.15 && DownloadTuck.turn == 45 && DownloadTuck.scale == 0.5)
        #expect(DownloadTuck.bounceDuration == 0.25 && DownloadTuck.bouncePeak > 1.2)
    }

    /// Through the button and out of the window, never stopping on the button.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theThrownGlyphFallsOutOfTheWindow() {
        let path = DownloadFlightPath(start: CGPoint(x: 600, y: 300), end: CGPoint(x: 34, y: 860))
        let onButton = path.point(at: path.landing)
        #expect(abs(onButton.x - 34) < 0.01 && abs(onButton.y - 860) < 0.01)
        #expect(abs(path.point(at: path.apexTime).y - 210) < 0.01)
        #expect(path.diameter(at: 0) == 32 && abs(path.diameter(at: path.landing) - 10) < 0.01)
        let gone = path.gone(below: 890)
        #expect(gone > path.landing)
        #expect(path.point(at: gone).y - path.diameter(at: gone) / 2 >= 890)
        #expect(path.diameter(at: gone) < 10)
        // A bottom edge above the button (no such window, but no NaN either) ends it on the button.
        #expect(path.gone(below: 100) == path.landing)
    }

    /// With the sidebar hidden a download lands on a button over the page; a page in full screen is left alone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aHiddenSidebarsDownloadLandsOnThePage() {
        #expect(DownloadLandingButton.target(sidebarOnScreen: true, pageFullScreen: false) == .sidebar)
        #expect(DownloadLandingButton.target(sidebarOnScreen: false, pageFullScreen: false) == .page)
        #expect(DownloadLandingButton.target(sidebarOnScreen: false, pageFullScreen: true) == .none)
    }

    /// Arc's button: 46 pt, 20 in from the page's corner, the badge on its top corner; mirrored for a right-hand sidebar.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theLandingButtonSitsInThePagesCorner() {
        let page = CGRect(x: 10, y: 10, width: 1180, height: 780)
        let left = DownloadLandingButton.frame(onPage: page, sidebarOnRight: false)
        let right = DownloadLandingButton.frame(onPage: page, sidebarOnRight: true)
        #expect(left == CGRect(x: 30, y: 30, width: 46, height: 46))
        #expect(right == CGRect(x: 1124, y: 30, width: 46, height: 46))
        #expect(DownloadLandingButton.badgeCentre(on: left, sidebarOnRight: false) == CGPoint(x: 71, y: 72))
        #expect(DownloadLandingButton.badgeCentre(on: right, sidebarOnRight: true) == CGPoint(x: 1129, y: 72))
    }

    /// The glyph arrives as big as the badge that takes its place.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theGlyphLandsAtTheBadgesSize() {
        let path = DownloadFlightPath(start: CGPoint(x: 600, y: 300), end: CGPoint(x: 71, y: 728), landed: DownloadLandingButton.badge)
        #expect(abs(path.diameter(at: path.landing) - DownloadLandingButton.badge) < 0.01)
        #expect(abs(path.diameter(at: path.apexTime) - 48) < 0.01)
    }

    /// A pointer beside the button in the bar has half a second to get up to the list; anywhere else it closes at once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theBarBesideTheButtonGivesTheListTime() {
        #expect(DownloadsTrayMotion.closeDelay(pointerInDock: true) == 0.5)
        #expect(DownloadsTrayMotion.closeDelay(pointerInDock: false) < 0.1)
        #expect(DownloadsTrayMotion.openDelay(binShown: true) == 0)
        #expect(DownloadsTrayMotion.openDelay(binShown: false) == 0.125)
    }

    /// Opening, the rows fan out of a stack over the button; closing, the bottom one leaves first.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theRowsFanOutAndFallBack() {
        let from = (0..<4).map(DownloadsTrayMotion.openOffset(row:))
        #expect(from == [24, 66, 108, 150])
        #expect((0..<4).map(DownloadsTrayMotion.closeDelay(row:)) == [0, 0.015, 0.03, 0.045])
    }

    /// The tabs never show through the leaving rows: they come back when the bottom row has gone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theTabsComeBackAfterTheRows() {
        #expect(DownloadsTrayMotion.shadeDelay(opening: true) == 0)
        #expect(DownloadsTrayMotion.shadeDelay(opening: false) >= DownloadsTrayMotion.closeDuration + DownloadsTrayMotion.closeDelay(row: 0))
    }

    /// Seen in the list, a finished download is off the button; one still running goes back to it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func onlyARunningDownloadGoesBackToTheButton() {
        #expect(DownloadsTrayMotion.returnsToButton(running: true))
        #expect(!DownloadsTrayMotion.returnsToButton(running: false))
    }
}
