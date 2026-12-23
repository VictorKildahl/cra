import Testing
@testable import CraCore

/// When a recording of a page's colours has seen enough (page-pre-frame-canvas ended before a slow page drew).
struct ShownColoursTests {
    private func recorded(_ frames: [(String, Int)], awaiting: String? = "0D1117") -> ShownColours {
        var shown = ShownColours(awaiting: awaiting)
        for (colour, count) in frames { for _ in 0..<count { shown.add(colour) } }
        return shown
    }

    @Test func framesOfOneColourAreOneRun() {
        #expect(recorded([("000000", 3), ("FFFFFF", 1), ("000000", 2)]).text == "000000x3 FFFFFFx1 000000x2")
        #expect(recorded([]).text == "none")
    }

    @Test func aPageThatHasNotDrawnIsWaitedForHoweverLong() {
        #expect(!recorded([("000000", 5000)]).isSettled)
        #expect(!recorded([("000000", 5000), ("FFFFFF", 200)]).isSettled)
    }

    @Test func itEndsHalfASecondAfterThePageDrew() {
        #expect(!recorded([("000000", 90), ("0D1117", ShownColours.settledFrames - 1)]).isSettled)
        #expect(recorded([("000000", 90), ("0D1117", ShownColours.settledFrames)]).isSettled)
    }

    @Test func aFlashAfterItDrewStartsTheWaitOver() {
        #expect(!recorded([("0D1117", 20), ("FFFFFF", 1), ("0D1117", 20)]).isSettled)
        #expect(recorded([("0D1117", 20), ("FFFFFF", 1), ("0D1117", ShownColours.settledFrames)]).isSettled)
    }

    /// A display's colour profile moves each channel a little, and the frames needn't all be the same.
    @Test func theDisplaysProfileMayMoveTheColour() {
        #expect(recorded([("0F1218", 15), ("101319", 15)]).isSettled)
        #expect(!recorded([("171B21", 60)]).isSettled)
    }

    /// A Peek of a dark page over the same dark page (page-pre-frame-canvas-drawn): the one under it isn't the Peek's.
    @Test func thePageUnderAPeekIsNotTakenForThePeeks() {
        #expect(!recorded([("0D1117", 200)], awaiting: "000000,0D1117").isSettled)
        #expect(!recorded([("0D1117", 200), ("000000", 90)], awaiting: "000000,0D1117").isSettled)
        #expect(recorded([("0D1117", 200), ("000000", 90), ("0D1117", 30)], awaiting: "000000,0D1117").isSettled)
    }

    @Test func withoutAColourItNeverEndsEarly() {
        #expect(!recorded([("0D1117", 5000)], awaiting: nil).isSettled)
    }
}
