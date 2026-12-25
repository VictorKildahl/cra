import CraCore
import Testing

/// "Image editor: the bar of colours is hidden for a shape near the top of the capture" (#2710).
/// The colour picker stays inside the canvas or capture card: above when there is room, below when
/// the top edge leaves none, clamped across with its arrow aimed at the shape, and inside clear of
/// the toolbar when neither side fits.
struct EaselColorPickerTests {
    typealias P = Easel.ColorPicker
    let card = Easel.Rect(x: 0, y: 0, width: 600, height: 400)
    let toolbar = Easel.Rect(x: 12, y: 344, width: 272, height: 44)

    @Test(.bug("https://github.com/crabrowser/cra/issues/2710"))
    func aboveAndCentredWhenThereIsRoom() {
        let shape = Easel.Rect(x: 250, y: 200, width: 100, height: 40)
        let placed = P.placement(for: shape, in: card, avoiding: toolbar)
        #expect(placed.side == .above)
        #expect(placed.frame == Easel.Rect(x: 210, y: 118, width: 180, height: 75))
        #expect(placed.arrowX == 90)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2710"))
    func flipsBelowWhenNearTopEdge() {
        let line = Easel.Rect(x: 220, y: 12, width: 120, height: 8)
        let placed = P.placement(for: line, in: card, avoiding: toolbar)
        #expect(placed.side == .below)
        #expect(placed.frame == Easel.Rect(x: 190, y: 27, width: 180, height: 75))
        #expect(placed.arrowX == 90)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2710"))
    func clampsAcrossAndAimsArrowAtShape() {
        let left = Easel.Rect(x: 4, y: 200, width: 16, height: 30)
        let leftPlaced = P.placement(for: left, in: card, avoiding: toolbar)
        #expect(leftPlaced.side == .above)
        #expect(leftPlaced.frame.x == P.edgeInset)
        #expect(leftPlaced.arrowX == P.cornerRadius + P.arrowHalfWidth)

        // Wider picker with Filled + Outline near the top-right corner stays inside the card.
        let right = Easel.Rect(x: 540, y: 10, width: 50, height: 30)
        let rightPlaced = P.placement(for: right, in: card, offersFill: true, avoiding: toolbar)
        #expect(rightPlaced.side == .below)
        #expect(rightPlaced.frame.width == P.baseWidth + P.fillWidth)
        #expect(rightPlaced.frame.x + rightPlaced.frame.width == card.width - P.edgeInset)
        #expect(rightPlaced.frame.x + rightPlaced.arrowX == right.x + right.width / 2)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2710"))
    func fallsBackInsideAndClearOfToolbarWhenNeitherSideFits() {
        // Tall shape filling the card's height: sits inside near the top, clear of the bottom toolbar.
        let tall = Easel.Rect(x: 40, y: 10, width: 120, height: 380)
        let tallPlaced = P.placement(for: tall, in: card, avoiding: toolbar)
        #expect(tallPlaced.side == .inside)
        #expect(tallPlaced.frame.height == P.panelHeight)
        #expect(tallPlaced.frame.y == P.edgeInset)
        #expect(tallPlaced.frame.y + tallPlaced.frame.height <= toolbar.y)

        // Shape sitting over the bottom-left toolbar: above would touch the toolbar, so it moves clear above it.
        let bottom = Easel.Rect(x: 40, y: 365, width: 80, height: 25)
        let bottomPlaced = P.placement(for: bottom, in: card, avoiding: toolbar)
        #expect(bottomPlaced.side == .inside)
        #expect(bottomPlaced.frame.y + bottomPlaced.frame.height == toolbar.y - P.edgeInset)

        // Short banner capture: neither above nor below fits vertically, and moving beside the toolbar avoids it.
        let banner = Easel.Rect(x: 0, y: 0, width: 600, height: 90)
        let bannerBar = Easel.Rect(x: 12, y: 34, width: 272, height: 44)
        let bannerShape = Easel.Rect(x: 40, y: 10, width: 80, height: 10)
        let bannerPlaced = P.placement(for: bannerShape, in: banner, avoiding: bannerBar)
        #expect(bannerPlaced.side == .inside)
        #expect(bannerPlaced.frame.x == bannerBar.x + bannerBar.width + P.edgeInset)
        #expect(bannerPlaced.frame.x + bannerPlaced.frame.width <= banner.width - P.edgeInset)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2710"))
    func unboundedFallsBackToArcAbove() {
        let shape = Easel.Rect(x: 20, y: 10, width: 60, height: 20)
        let placed = P.placement(for: shape, in: nil)
        #expect(placed.side == .above)
        #expect(placed.frame == Easel.Rect(x: -40, y: -72, width: 180, height: 75))
        #expect(placed.arrowX == 90)
    }
}
