import CoreGraphics
import Testing
@testable import CraCore

/// Settings can be dragged taller and comes back at that height, on the screen (Discussion #2138).
struct SettingsWindowFrameTests {
    let screen = CGRect(x: 0, y: 50, width: 1512, height: 900)

    private func reopened(_ frame: CGRect, on screens: [CGRect]? = nil) -> CGRect {
        SettingsWindowFrame.reopened(frame, openingHeight: 650, screens: screens ?? [screen])
    }

    @Test func aDraggedHeightThatFitsComesBackAsItWas() {
        let tall = CGRect(x: 300, y: 80, width: 864, height: 820)
        #expect(reopened(tall) == tall)
    }

    @Test func aWindowNobodyDraggedStaysWhereItWasLeft() {
        let low = CGRect(x: 300, y: -200, width: 864, height: 650)
        #expect(reopened(low) == low)
    }

    @Test func aTallWindowIsCutToAShorterScreen() {
        let tall = CGRect(x: 300, y: -300, width: 864, height: 1200)
        #expect(reopened(tall) == CGRect(x: 300, y: 50, width: 864, height: 900))
    }

    @Test func aTallWindowPartlyBelowTheScreenMovesUp() {
        #expect(reopened(CGRect(x: 300, y: -100, width: 864, height: 800)) == CGRect(x: 300, y: 50, width: 864, height: 800))
    }

    @Test func itNeverGetsShorterThanItOpens() {
        let short = CGRect(x: 0, y: 0, width: 1024, height: 575)
        #expect(reopened(CGRect(x: 80, y: 0, width: 864, height: 800), on: [short])
                == CGRect(x: 80, y: -75, width: 864, height: 650))
    }

    @Test func theScreenItIsMostlyOnDecides() {
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1300)
        let tall = CGRect(x: 1400, y: 20, width: 864, height: 1200)
        #expect(reopened(tall, on: [screen, second]) == tall)
    }

    @Test func offEveryScreenItIsLeftToMacOS() {
        let gone = CGRect(x: 5000, y: 0, width: 864, height: 1200)
        #expect(reopened(gone) == gone)
        #expect(reopened(gone, on: []) == gone)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2522"))
    func searchButtonFocusRingFitsInsideTitleBar() {
        let width: CGFloat = 864
        let titleBarHeight: CGFloat = 32
        let frame = SettingsWindowFrame.searchButtonFrame(windowWidth: width)
        #expect(SettingsWindowFrame.focusRingFits(frame, windowWidth: width, titleBarHeight: titleBarHeight))
        #expect(frame.minY >= SettingsWindowFrame.focusRingOutset)
        #expect(frame.maxY + SettingsWindowFrame.focusRingOutset <= titleBarHeight)
        #expect(width - frame.maxX >= SettingsWindowFrame.focusRingOutset)
        // A button flush with the top edge clips its focus ring.
        let flushTop = CGRect(x: width - 8 - 28, y: 0, width: 28, height: 28)
        #expect(!SettingsWindowFrame.focusRingFits(flushTop, windowWidth: width, titleBarHeight: titleBarHeight))
    }
}
