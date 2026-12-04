import CraCore
import Foundation
import Testing

/// Arc's capture hover bar: ▶/⏸ flips the card between its screenshot and the live website, left
/// of the ↗ that opens the page (#1168).
struct EaselCaptureBarTests {
    let card = Easel.Rect(x: 100, y: 200, width: 300, height: 200)
    let liveable = Easel.Capture(url: "https://example.com", image: "a.png", viewport: .init(1280, 800), area: .init(x: 0, y: 0, width: 300, height: 200))

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1168"))
    func theBarFlipsACaptureBetweenScreenshotAndLive() {
        #expect(Easel.captureBarButtons(liveable) == [.showLive, .open])
        var live = liveable
        live.live = true
        #expect(Easel.captureBarButtons(live) == [.showScreenshot, .open])
        // One with no page position (an older capture) can't go live: only the ↗.
        #expect(Easel.captureBarButtons(Easel.Capture(url: "https://example.com", image: "a.png")) == [.open])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1168"))
    func theButtonsSitAtTheBarsRightEnd() {
        let bar = Easel.captureBarRect(card: card)
        #expect(bar == Easel.Rect(x: 106, y: 358, width: 288, height: 36))
        let rects = Easel.captureBarButtonRects(liveable, card: card)
        #expect(rects.map(\.0) == [.showLive, .open])
        // ↗ 6 pt in from the bar's right end, ▶ 4 pt left of it, both 23 pt and centred in the bar.
        #expect(rects[1].1 == Easel.Rect(x: 365, y: 364.5, width: 23, height: 23))
        #expect(rects[0].1 == Easel.Rect(x: 338, y: 364.5, width: 23, height: 23))
        #expect(Easel.captureBarButton(at: .init(349, 376), liveable, card: card) == .showLive)
        #expect(Easel.captureBarButton(at: .init(376, 376), liveable, card: card) == .open)
        #expect(Easel.captureBarButton(at: .init(363, 376), liveable, card: card) == nil)
        #expect(Easel.captureBarButton(at: .init(200, 300), liveable, card: card) == nil)
        // A card too small for the bar has no buttons.
        #expect(Easel.captureBarButton(at: .init(349, 376), liveable, card: .init(x: 100, y: 200, width: 80, height: 200)) == nil)
    }
}
