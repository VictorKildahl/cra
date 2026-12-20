import CoreGraphics
import CraCore
import Testing

struct SidebarSlidePageTests {
    @Test func aPageThatStaysPutHasNoDrift() {
        var slide = SidebarSlidePage()
        #expect(slide.isEmpty)
        for _ in 0..<5 { slide.record(CGRect(x: 10, y: 10, width: 1380, height: 800)) }
        #expect(!slide.isEmpty)
        #expect(slide.drift == 0)
    }

    @Test func aPageThatRidesItsCardDriftsBySidebarWidth() {
        var slide = SidebarSlidePage()
        for x in [260.0, 152, 80, 37, 17, 10] { slide.record(CGRect(x: x, y: 10, width: 1380, height: 800)) }
        #expect(slide.drift == 250)
        #expect(slide.samples == 6)
    }

    @Test func theCardsRightEdgeStaysPut() {
        let from = CGRect(x: 260, y: 10, width: 1130, height: 800), to = CGRect(x: 10, y: 10, width: 1380, height: 800)
        #expect(SidebarSlidePage.frame(from: from, to: to, progress: 0) == from)
        #expect(SidebarSlidePage.frame(from: from, to: to, progress: 1) == to)
        for p in [0.25, 0.43, 0.72, 0.97] {
            let f = SidebarSlidePage.frame(from: from, to: to, progress: p)
            #expect(abs(f.maxX - 1390) < 1e-9)
            #expect(f.minX < from.minX && f.minX > to.minX)
        }
    }

    /// Full screen, 10 Nov: a sample taken before the slide's first layout was drawn still showed the
    /// page where it was before ⌘S, and the readout called that 328 pt of movement.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/317"))
    func thePictureFromBeforeTheSlideIsNotMovement() {
        var slide = SidebarSlidePage()
        slide.record(CGRect(x: 328, y: 10, width: 1582, height: 1060), drawn: false)
        #expect(slide.isEmpty)
        for _ in 0..<5 { slide.record(CGRect(x: 0, y: 0, width: 1920, height: 1080), drawn: true) }
        slide.record(CGRect(x: 0, y: 0, width: 1920, height: 1080), drawn: false)
        #expect(slide.drift == 0)
        #expect(slide.samples == 6)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/317"))
    func onceDrawnEverySampleCounts() {
        var slide = SidebarSlidePage()
        slide.record(CGRect(x: 10, y: 0, width: 100, height: 10), drawn: true)
        slide.record(CGRect(x: 60, y: 0, width: 100, height: 10), drawn: false)
        #expect(slide.drift == 50)
    }

    @Test func eitherEdgeMovingCounts() {
        var slide = SidebarSlidePage()
        slide.record(CGRect(x: 10, y: 0, width: 100, height: 10))
        slide.record(CGRect(x: 10, y: 0, width: 130, height: 10))
        #expect(slide.drift == 30)
    }

    /// A live slide (Arc's): the page's edge beside the sidebar follows the card, the far edge stays.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/613"))
    func aLiveSlideMovesOnlyTheNearEdge() {
        var slide = SidebarSlidePage()
        for x in [260.0, 152, 80, 37, 17, 10] { slide.record(CGRect(x: x, y: 10, width: 1390 - x, height: 800)) }
        #expect(slide.nearEdgeDrift(sidebarOnLeft: true) == 250)
        #expect(slide.farEdgeDrift(sidebarOnLeft: true) == 0)
        #expect(slide.farEdgeDrift(sidebarOnLeft: false) == 250)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/613"))
    func arcsSlideResizesThePageAsItGoes() {
        #expect(SidebarSlidePages.arcs == .live)
        #expect(!SidebarSlidePages.live.freezesPages)
        #expect(SidebarSlidePages.frozen.freezesPages)
        #expect(SidebarSlidePages(rawValue: "frozen") == .frozen)
        #expect(SidebarSlidePages.held.holdsPages && !SidebarSlidePages.held.freezesPages)
        #expect(!SidebarSlidePages.live.holdsPages && !SidebarSlidePages.frozen.holdsPages)
    }

    /// Resized on every frame of the slide, a heavy page showed 3–6 layouts as Chromium caught up after it; held, one.
    @Test func pagesKeepTheirSizeUntilTheSlideEnds() {
        #expect(SidebarSlidePages.standard == .held)
    }

    @Test func countsThePageSizes() {
        var held = SidebarSlidePage()
        for x in stride(from: 0, through: 300, by: 30) { held.record(CGRect(x: CGFloat(x), y: 0, width: 1100, height: 800)) }
        held.record(CGRect(x: 300, y: 0, width: 1400, height: 800))
        #expect(held.sizes == 2)
        var live = SidebarSlidePage()
        for x in stride(from: 0, through: 300, by: 30) { live.record(CGRect(x: CGFloat(x), y: 0, width: 1400 - CGFloat(x), height: 800)) }
        #expect(live.sizes == 11)
    }
}
