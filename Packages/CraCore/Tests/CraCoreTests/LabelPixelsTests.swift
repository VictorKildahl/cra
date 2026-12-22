import CraCore
import Testing

/// Names on whole pixels on a 1x screen (#2374), as macOS 26 draws them (measured in a 1x window, 22 Dec 2026).
struct LabelPixelsTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2374")) func aHalfPixelNameGoesWhereMacOS26DrawsIt() {
        for (y, drawn) in [(10.0, 10.0), (10.25, 10), (10.5, 10), (10.75, 10), (11, 11), (11.5, 11), (12, 12), (-0.5, -1)] {
            #expect(LabelPixels.whole(bottom: y, scale: 1) == drawn, "\(y)")
        }
        // Whole already but for a sum's last digits: it stays.
        #expect(LabelPixels.whole(bottom: 0.1 + 0.2 + 10.7 - 1e-9, scale: 1) == 11)
        #expect(LabelPixels.whole(bottom: 11.5, scale: 2) == 11.5)
        #expect(LabelPixels.whole(bottom: 11.5, scale: 0) == 11.5)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2374")) func onlyWhereMacOSSmearsIt() {
        #expect(LabelPixels.applies(scale: 1, macOSMajor: 15))
        #expect(LabelPixels.applies(scale: 1, macOSMajor: 14))
        #expect(!LabelPixels.applies(scale: 1, macOSMajor: 26))
        #expect(!LabelPixels.applies(scale: 2, macOSMajor: 15))
        #expect(!LabelPixels.applies(scale: 0, macOSMajor: 15))
    }
}
