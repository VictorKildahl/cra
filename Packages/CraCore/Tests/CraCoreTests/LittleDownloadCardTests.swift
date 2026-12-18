import CoreGraphics
import CraCore
import Testing

/// #1928: Little Arc's download card over the page's bottom left corner.
struct LittleDownloadCardTests {
    /// A download that starts takes the card; its progress keeps it; its end takes the card away.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1928")) func aDownloadShowsWhileItRuns() {
        var card = LittleDownloadCard()
        #expect(card.shown == nil)
        card.report(7, running: true)
        #expect(card.shown == 7)
        card.report(7, running: true)
        #expect(card.shown == 7)
        card.report(7, running: false)
        #expect(card.shown == nil)
    }

    /// The newest download takes the card, an older one's progress doesn't take it back, and another's end leaves it.
    /// Once the card's own one ends, a download still running takes it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1928")) func theNewestDownloadHasTheCard() {
        var card = LittleDownloadCard()
        card.report(1, running: true)
        card.report(2, running: true)
        #expect(card.shown == 2)
        card.report(1, running: true)
        #expect(card.shown == 2)
        card.report(1, running: false)
        #expect(card.shown == 2)
        card.report(3, running: true)
        card.report(3, running: false)
        #expect(card.shown == nil)
        card.report(2, running: true)
        #expect(card.shown == 2)
        // A report on one that already ended (Chromium reports the end again) brings nothing back.
        card.report(2, running: false)
        card.report(3, running: false)
        #expect(card.shown == nil)
    }

    /// Arc's ✕ shows under the pointer only, and only while the download runs.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1928")) func theCancelShowsUnderThePointer() {
        #expect(LittleDownloadCard.showsCancel(running: true, hovered: true))
        #expect(!LittleDownloadCard.showsCancel(running: true, hovered: false))
        #expect(!LittleDownloadCard.showsCancel(running: false, hovered: true))
    }

    /// Arc's place and size: the page's bottom left corner, 24 pt in; narrower in a narrow window; none on a tiny page.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1928")) func theCardSitsBottomLeftOnThePage() {
        let page = CGRect(x: 100, y: 200, width: 640, height: 480)
        #expect(LittleDownloadCard.frame(page: page) == CGRect(x: 124, y: 224, width: 288, height: 56))
        #expect(LittleDownloadCard.frame(page: CGRect(x: 0, y: 0, width: 260, height: 300))?.width == 212)
        #expect(LittleDownloadCard.frame(page: CGRect(x: 0, y: 0, width: 200, height: 300)) == nil)
        #expect(LittleDownloadCard.frame(page: CGRect(x: 0, y: 0, width: 640, height: 90)) == nil)
    }
}
