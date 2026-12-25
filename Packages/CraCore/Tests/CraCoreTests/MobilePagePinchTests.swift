import CoreGraphics
@testable import CraCore
import Testing

/// What a pinch in on an iPhone page does (GitHub #2652).
struct MobilePagePinchTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func aPinchOpensTheTabRowOnlyWithPinchToSummarizeOff() {
        #expect(MobilePagePinch.action(pinchToSummarize: true, canSummarize: true) == .summarize)
        #expect(MobilePagePinch.action(pinchToSummarize: false, canSummarize: true) == .tabRow)
        #expect(MobilePagePinch.action(pinchToSummarize: false, canSummarize: false) == .tabRow)
        #expect(MobilePagePinch.action(pinchToSummarize: true, canSummarize: false) == nil, "nobody switched it off there")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func zoomingStaysThePages() {
        #expect(MobilePagePinch.starts(zoom: 1, minimumZoom: 1))
        #expect(!MobilePagePinch.starts(zoom: 1.5, minimumZoom: 1), "a zoomed page zooms back out")
        #expect(MobilePagePinch.starts(zoom: 0.4, minimumZoom: 0.4), "a wide page at its smallest isn't zoomed")
        #expect(MobilePagePinch.turn(scale: 1.05) == .apart, "pinching out zooms the page")
    }

    /// iOS asks whether a pinch may start before the fingers have moved: closing ones measured 1.000138.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func theFirstReadingOfAPinchDecidesNothing() {
        for scale: CGFloat in [0.999938, 1, 1.000138] { #expect(MobilePagePinch.turn(scale: scale) == nil) }
        #expect(MobilePagePinch.turn(scale: 0.95) == .together)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func thePageShrinksWithTheFingersAndASmallPinchFallsBack() {
        #expect(MobilePagePinch.rowProgress(scale: 1) == 0)
        #expect(MobilePagePinch.rowProgress(scale: 0.75) == 0.5)
        #expect(MobilePagePinch.rowProgress(scale: 0.5) == 1)
        #expect(MobilePagePinch.rowProgress(scale: 0.2) == 1)
        #expect(MobilePagePinch.rowProgress(scale: 1.3) == 0, "fingers apart again: the whole page")
        #expect(MobilePagePinch.commits(scale: 0.6))
        #expect(!MobilePagePinch.commits(scale: 0.9))
    }
}
