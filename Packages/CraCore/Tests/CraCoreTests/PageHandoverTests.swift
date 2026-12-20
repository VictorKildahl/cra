import CraCore
import Testing

/// Between a page and the next one in its tab, the page area shows the colour of the page left until the next one
/// draws, not white (#2070, as Arc 1.178.2 does on a link from a light site to a dark one).
@Suite struct PageHandoverTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2070"))
    func theGapShowsThePageLeft() {
        // A light page reported its colour: a link from it leaves that colour, not Arc's white canvas.
        #expect(PageHandover.colour(after: "#f2f2f2", leaving: nil) == "#F2F2F2")
        // The navigation's start reports "" (the next page has no colour yet): the page left keeps its own.
        #expect(PageHandover.colour(after: "", leaving: "#F2F2F2") == "#F2F2F2")
        // The next page drew and reported its colour: that is the one the following link leaves.
        #expect(PageHandover.colour(after: "#0D1117", leaving: "#F2F2F2") == "#0D1117")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2070"))
    func noColourLeavesArcsCanvas() {
        // A new tab's first page: nothing was reported, so the canvas shows, as before.
        #expect(PageHandover.colour(after: "", leaving: nil) == nil)
        // A page that draws see-through (an Easel) or a report Cra can't read leaves no colour.
        #expect(PageHandover.colour(after: "clear", leaving: "#FFFFFF") == nil)
        #expect(PageHandover.colour(after: "#12345", leaving: "#FFFFFF") == nil)
        #expect(PageHandover.colour(after: "#GG0000", leaving: "#FFFFFF") == nil)
        #expect(PageHandover.colour(after: "#11223344", leaving: "#FFFFFF") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2070"))
    func capturesWaitForTheFirstContentfulPaint() {
        // A page that loaded but hasn't drawn its content isn't captured: the capture would put its empty document
        // on screen, white, in place of the page left.
        #expect(!PageHandover.capturesNow(painted: false, waited: 0))
        #expect(!PageHandover.capturesNow(painted: false, waited: PageHandover.holdLimit - PageHandover.paintCheckInterval))
        // Once it has, or once the engine stops holding the page left anyway, it is.
        #expect(PageHandover.capturesNow(painted: true, waited: 0))
        #expect(PageHandover.capturesNow(painted: false, waited: PageHandover.holdLimit))
        // A page that can't say (no answer, Safari's engine) is captured as before.
        #expect(PageHandover.capturesNow(painted: nil, waited: 0))
        // The engine holds the page left as long as Chromium's browser keeps it (blink::kNewContentRenderingDelay).
        #expect(PageHandover.holdLimit == 4)
    }
}
