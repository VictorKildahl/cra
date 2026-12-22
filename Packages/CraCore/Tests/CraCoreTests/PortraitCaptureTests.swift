import CoreGraphics
import CraCore
import Testing

/// Arc's Capture in Portrait Mode (Arc 1.176.1, measured 7 Dec 2026): the visible page framed on a background,
/// not a phone-width shot (GitHub #1295).
struct PortraitCaptureTests {
    typealias P = PortraitCapture

    /// Arc's images are 5088 px wide whatever the window: the page 4320 px wide with 384 px of background on every
    /// side, the height following the page (a 2520 × 1323 pt page gave 5088 × 3036, a 1387 × 917 pt one 5088 × 3624).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1295"))
    func imageIsArcsFramedPage() {
        let wide = P.layout(page: CGSize(width: 2520, height: 1323), watermarkAspect: 254.0 / 32)
        #expect(wide.canvas == CGSize(width: 5088, height: 3036))
        #expect(wide.page == CGRect(x: 384, y: 384, width: 4320, height: 2268))
        #expect(wide.frame == CGRect(x: 367, y: 367, width: 4354, height: 2302))
        // "Captured with …" 60 px tall, centred in the bottom margin (Arc's ink: 2813–2872).
        let mark = try! #require(wide.watermark)
        #expect(mark.height == 60)
        #expect(mark.midX == 2544)
        #expect(abs(mark.minY - 2814) <= 1)

        let narrow = P.layout(page: CGSize(width: 1387, height: 917), watermarkAspect: nil)
        #expect(narrow.canvas.width == 5088)
        #expect(abs(narrow.canvas.height - 3624) <= 2)
        #expect(narrow.watermark == nil)
        // A tall page (a narrow window) makes a tall image.
        #expect(P.layout(page: CGSize(width: 400, height: 900), watermarkAspect: nil).canvas.height > 5088)
    }

    /// The choices are remembered as Arc's are; a fresh Cra starts on the site's colour with the watermark shown.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1295"))
    func choicesRoundTrip() {
        #expect(P.Choices(stored: [:]) == P.Choices(background: .website, colorPosition: 0.5, hidesWatermark: false))
        let picked = P.Choices(background: .wallpaper, colorPosition: 0.25, hidesWatermark: true)
        #expect(P.Choices(stored: picked.stored) == picked)
        #expect(P.Choices(stored: [P.Choices.backgroundKey: 9]).background == .website)
        #expect(P.Choices(colorPosition: 3).colorPosition == 1)
    }

    /// The slider runs Arc's colours: pale pink, pink, red, orange, yellow, green, cyan, slate blue.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1295"))
    func sliderColours() {
        #expect(P.sliderColor(at: 0).bytes == [255, 217, 216])
        #expect(P.sliderColor(at: 1).bytes == [98, 116, 181])
        #expect(P.sliderColor(at: 0.5).bytes == [255, 118, 23])
        #expect(P.sliderColor(at: 0.025).bytes == [255, 205, 213])
        // The knob stays on the track; a click past either end takes that end.
        #expect(P.Popover.sliderPosition(atX: 0) == 0)
        #expect(P.Popover.sliderPosition(atX: 500) == 1)
        #expect(abs(P.Popover.sliderPosition(atX: P.Popover.slider.midX) - 0.5) < 0.001)
        #expect(P.Popover.knobCenterX(for: 0.5) == P.Popover.slider.midX)
    }

    /// Use Website Color on a #1F6FEB page: Arc's preview ran from 22/223/254 on the left to 29/115/254 on the right.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1295"))
    func websiteGradient() {
        let base = try! #require(P.parseColor("#1F6FEB"))
        let g = P.gradient(for: base)
        func near(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= 12 } }
        #expect(near(g.leading.bytes, [22, 223, 254]), "\(g.leading.bytes)")
        #expect(near(g.trailing.bytes, [29, 115, 254]), "\(g.trailing.bytes)")
        // A grey site stays grey (no hue to turn).
        let grey = P.gradient(for: P.RGB(bytes: 128, 128, 128))
        #expect(grey.leading.bytes == [128, 128, 128] && grey.trailing.bytes == [128, 128, 128])
        #expect(P.parseColor("rgb(31, 111, 235)") == base)
        #expect(P.parseColor("#fff") == P.RGB(bytes: 255, 255, 255))
        #expect(P.parseColor("transparent") == nil)
    }

    /// The preview: the page 140 pt wide (a 2520 × 1323 page read 140 × 73 in Arc's accessibility frames, a
    /// 1387 × 917 one 140 × 92), centred in the 240 × 128 preview; a tall page is fitted by its height.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1295"))
    func previewPage() {
        let wide = P.Popover.pageRect(for: CGSize(width: 2520, height: 1323))
        #expect(wide.size == CGSize(width: 140, height: 73))
        #expect(wide.midX == P.Popover.preview.midX && wide.midY == P.Popover.preview.midY)
        #expect(P.Popover.pageRect(for: CGSize(width: 1387, height: 917)).size == CGSize(width: 140, height: 92))
        #expect(P.Popover.pageRect(for: CGSize(width: 400, height: 900)).height == 96)
    }

    /// The developer bar appearing under a pointer that lies still isn't a hover (#2359).
    @Test
    func onlyAPointerThatJustMovedOpensThePreview() {
        #expect(P.opensOnHover(secondsSinceMove: 0))
        #expect(P.opensOnHover(secondsSinceMove: 0.2))
        #expect(!P.opensOnHover(secondsSinceMove: 0.5))
        #expect(!P.opensOnHover(secondsSinceMove: 30))
    }
}
