import CoreGraphics
import CraCore
import Testing

/// An extension popup's page inside Cra's frame window (GitHub #701).
struct ExtensionPopupFrameTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/701"))
    func thePageSitsInsideTheWindowsBorderAndCorners() {
        // macOS 26 rounds a titled window's corners by 16 pt: the page, 1 pt in, by 15.
        #expect(ExtensionPopupFrame.border == 1)
        #expect(ExtensionPopupFrame.pageCornerRadius(windowRadius: 16) == 15)
        #expect(ExtensionPopupFrame.pageCornerRadius(windowRadius: 0) == 0)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func theTitleBarAndLightsAreArcs() {
        // Measured in Arc's popup: the page 34 pt under the window's top, lights 14 pt, 23 apart, centred in the bar.
        #expect(ExtensionPopupFrame.titleBarHeight == 34)
        #expect(ExtensionPopupFrame.lightDiameter == 14)
        #expect(ExtensionPopupFrame.lightCentre(0) == CGPoint(x: 18, y: 17))
        #expect(ExtensionPopupFrame.lightCentre(1) == CGPoint(x: 41, y: 17))
        #expect(ExtensionPopupFrame.lightCentre(2) == CGPoint(x: 64, y: 17))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func onlyThePagesBottomCornersAreCut() {
        let page = CGRect(x: 7, y: 7, width: 200, height: 300)
        for bottomAtMinY in [true, false] {
            let path = ExtensionPopupFrame.pageOutline(page, radius: 15, bottomAtMinY: bottomAtMinY)
            let bottom = bottomAtMinY ? page.minY + 1 : page.maxY - 1
            let top = bottomAtMinY ? page.maxY - 1 : page.minY + 1
            #expect(!path.contains(CGPoint(x: page.minX + 1, y: bottom)))
            #expect(!path.contains(CGPoint(x: page.maxX - 1, y: bottom)))
            #expect(path.contains(CGPoint(x: page.minX + 1, y: top)))
            #expect(path.contains(CGPoint(x: page.maxX - 1, y: top)))
            #expect(path.contains(CGPoint(x: page.midX, y: bottom)))
            #expect(path.contains(CGPoint(x: page.minX + 1, y: page.midY)))
        }
        // Too large a radius for the page is cut to half its width: still the page, round at the bottom.
        let small = ExtensionPopupFrame.pageOutline(CGRect(x: 0, y: 0, width: 10, height: 10), radius: 30, bottomAtMinY: true)
        #expect(small.contains(CGPoint(x: 5, y: 5)))
        #expect(!small.contains(CGPoint(x: 0.5, y: 0.5)))
    }
}
