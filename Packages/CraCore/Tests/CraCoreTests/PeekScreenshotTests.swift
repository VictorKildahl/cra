import CraCore
import Foundation
import Testing

/// The picture a Peek grows out of and closes back into comes from Chromium's Page.captureScreenshot,
/// which Chromium encodes on its UI thread, Cra's main thread. On a 5K display a PNG of the page
/// (4124 × 2660 px) held it so long that the card opened after ~195 ms instead of ~85 ms, without the
/// link's picture (GitHub #989).
struct PeekScreenshotTests {
    private var params: [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(PeekLayout.screenshotParams.utf8))) as? [String: Any] ?? [:]
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/989")) func aPeekAsksChromiumForAJPEGNotAPNG() {
        #expect(params["format"] as? String == "jpeg")
        #expect(params["optimizeForSpeed"] as? Bool == true)
        #expect((params["quality"] as? Int).map { (50...90).contains($0) } == true)
    }

    /// Chromium applies a clip by emulating the viewport, which lays the live page out again under the card.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/989")) func itTakesTheWholeViewportWithoutAClip() {
        #expect(params["clip"] == nil)
        #expect(params["captureBeyondViewport"] == nil)
    }
}
