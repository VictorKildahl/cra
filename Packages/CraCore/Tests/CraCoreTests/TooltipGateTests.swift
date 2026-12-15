import Testing
@testable import CraCore

struct TooltipGateTests {
    /// @giladgd's screenshots (#942): a screen capture tool came over Cra while the pointer rested on a button, and the
    /// tip showed over the capture anyway; Arc's didn't.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1732"))
    func noTipWhenAnotherWindowIsOverTheControlOrFocusWent() {
        #expect(TooltipGate.mayShow(pointerOnControl: true, ownWindowFrontmost: true, activeWhenWaitBegan: true, activeNow: true))
        #expect(!TooltipGate.mayShow(pointerOnControl: true, ownWindowFrontmost: false, activeWhenWaitBegan: true, activeNow: true),
                "another window is over the control at the pointer")
        #expect(!TooltipGate.mayShow(pointerOnControl: true, ownWindowFrontmost: true, activeWhenWaitBegan: true, activeNow: false),
                "Cra lost the focus during the wait")
        #expect(!TooltipGate.mayShow(pointerOnControl: false, ownWindowFrontmost: true, activeWhenWaitBegan: true, activeNow: true),
                "the pointer left the control")
        #expect(TooltipGate.mayShow(pointerOnControl: true, ownWindowFrontmost: true, activeWhenWaitBegan: false, activeNow: false),
                "a window of Cra in the background still shows its tips, as before")
    }
}
