import CoreGraphics
@testable import CraCore
import Testing

/// A crashed tab was an empty card, with nothing to say what happened (#2360).
@Suite(.bug("https://github.com/crabrowser/cra/issues/2360"))
struct CrashedPageTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2360"))
    func onlyAPageThatDidNotEndNormallyShowsTheCard() {
        for ended in ["crashed", "killed", "out of memory", "abnormal termination", "launch failed", "unknown"] {
            #expect(CrashedPage.shows(ended: ended), "\(ended)")
        }
        #expect(!CrashedPage.shows(ended: "normal exit"), "a tab put to sleep")
        #expect(!CrashedPage.shows(ended: ""), "the page is back")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2360"))
    func itReadsAsArcs() {
        #expect(CrashedPage.line.before + CrashedPage.line.link + CrashedPage.line.after == "Tab crashed. Maybe reload the page?")
        #expect(CrashedPage.codeText(15) == "Error code: 15")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2360"))
    func aTranslationPutsTheLinkWhereItReads() {
        let link = L10nSlots.at(0)
        #expect(CrashedPage.around("Fanen gik ned. Vil du \(link)?") == ("Fanen gik ned. Vil du ", "?"))
        #expect(CrashedPage.around("\(link) the page, it crashed") == ("", " the page, it crashed"))
        #expect(CrashedPage.around("Crashed: \(link)") == ("Crashed: ", ""))
    }

    /// The label was as wide as its text without a label's margins, so the last digit of the code was cut off.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2360"))
    func theErrorCodeIsNotCutOff() {
        let text = CGSize(width: 83.4, height: 16)
        let at = CrashedPage.codeFrame(card: CGSize(width: 1062, height: 860), text: text)
        #expect(at.width >= text.width + 2 * CrashedPage.labelMargin)
        #expect(at.maxX - CrashedPage.labelMargin == 1062 - CrashedPage.codeInset.width)
        #expect(at.maxY == 840)
    }

    /// Arc 1.178.2 on a 1389 x 944 card at 2x, and on the reporter's 811 x 649 one at 1x: both together in the middle.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2360"))
    func theFaceAndTheLineSitWhereArcsDo() throws {
        let big = CrashedPage.layout(card: CGSize(width: 1389, height: 944), line: CGSize(width: 227, height: 16), scale: 2)
        #expect(big.face == CGRect(x: 646.5, y: 381.5, width: 96, height: 103))
        #expect(big.line == CGRect(x: 581, y: 544, width: 227, height: 16))
        let at = CrashedPage.layout(card: CGSize(width: 811, height: 649), line: CGSize(width: 227, height: 16), scale: 1)
        let face = try #require(at.face)
        #expect(face == CGRect(x: 358, y: 234, width: 96, height: 103))
        #expect(at.line == CGRect(x: 292, y: 397, width: 227, height: 16))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2360"))
    func aLowSplitPaneKeepsTheLine() {
        let at = CrashedPage.layout(card: CGSize(width: 400, height: 180), line: CGSize(width: 227, height: 16), scale: 2)
        #expect(at.face == nil)
        #expect(at.line == CGRect(x: 86.5, y: 82, width: 227, height: 16))
    }
}
