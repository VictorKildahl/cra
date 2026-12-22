import CoreGraphics
import CraCore
import Testing

/// The helper that takes a pinch over the Picture in Picture window, once clicked, while another app is in front (#2400).
struct PictureInPicturePinchHelperTests {
    private let helper: Int32 = 10, finder: Int32 = 20, cra: Int32 = 30

    /// Without a click on the window the app in front keeps the keyboard, also for a moment on a two-finger swipe.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2400"))
    func twoFingersBeforeAClickLeaveTheAppInFrontAlone() {
        #expect(!PictureInPicturePinchTurn.takes(fingers: 2, craInFront: false, clicked: false, helperInFront: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2400"))
    func twoFingersAfterAClickBringTheHelperForward() {
        #expect(PictureInPicturePinchTurn.takes(fingers: 2, craInFront: false, clicked: true, helperInFront: false))
    }

    /// The window gave the helper the keyboard: the fingers still on it keep the helper in front.
    @Test func twoFingersKeepTheHelperInFront() {
        #expect(PictureInPicturePinchTurn.takes(fingers: 2, craInFront: false, clicked: false, helperInFront: true))
    }

    @Test(arguments: [0, 1, 3, 4])
    func anotherNumberOfFingersIsNoPinch(fingers: Int) {
        #expect(!PictureInPicturePinchTurn.takes(fingers: fingers, craInFront: false, clicked: true, helperInFront: false))
        #expect(!PictureInPicturePinchTurn.takes(fingers: fingers, craInFront: false, clicked: false, helperInFront: true))
    }

    /// macOS sends Cra the pinch itself then.
    @Test func withCraInFrontTheHelperStaysBehind() {
        #expect(!PictureInPicturePinchTurn.takes(fingers: 2, craInFront: true, clicked: true, helperInFront: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2400"))
    func aTouchAfterAClickBringsTheHelperForwardAndTheFrontGoesBack() {
        var turn = PictureInPicturePinchTurn()
        #expect(turn.remaining(at: 0) == nil, "nothing lent, nothing to give back")
        let asked1 = turn.touched(front: finder, helper: helper, at: 10)
        #expect(asked1, "the window was clicked: Cra only passes touches on after that")
        let asked2 = turn.touched(front: finder, helper: helper, at: 10.02)
        #expect(!asked2, "asked once while the activation lands")
        let asked3 = turn.touched(front: helper, helper: helper, at: 10.1)
        #expect(!asked3, "in front already")
        #expect(turn.lender == finder, "the helper is never its own lender")
        turn.pinched(at: 12)
        #expect(turn.remaining(at: 12.1)! > 0, "a long pinch keeps it in front")
        #expect(turn.remaining(at: 12.7) == 0)
        #expect(turn.giveBack(active: true, topmost: cra) == .init(heir: finder, keysToWindow: true))
        #expect(turn.remaining(at: 13) == nil)
        let asked4 = turn.touched(front: finder, helper: helper, at: 13)
        #expect(asked4, "and again for the next pinch")
    }

    @Test func anActivationThatNeverLandedIsAskedForAgain() {
        var turn = PictureInPicturePinchTurn()
        let asked5 = turn.touched(front: finder, helper: helper, at: 10)
        #expect(asked5)
        let asked6 = turn.touched(front: finder, helper: helper, at: 10.4)
        #expect(asked6)
    }

    /// The activation took longer than the linger: the front still goes back once it lands.
    @Test func anActivationThatLandsLateStillGivesTheFrontBack() {
        var turn = PictureInPicturePinchTurn()
        _ = turn.touched(front: finder, helper: helper, at: 10)
        #expect(turn.remaining(at: 10.7) == 0)
        #expect(turn.giveBack(active: false, topmost: finder) == nil, "not in front yet: nothing to give")
        #expect(turn.lender == finder)
        #expect(turn.remaining(at: 11) == 0, "landed: at once")
        #expect(turn.giveBack(active: true, topmost: finder) == .init(heir: finder, keysToWindow: true))
        #expect(turn.giveBack(active: true, topmost: finder) == nil, "once")
    }

    /// The user went to another app before the late activation landed: that app gets the front, and keeps the keyboard.
    @Test func anAppTheUserWentToMeanwhileGetsTheFront() {
        var turn = PictureInPicturePinchTurn()
        turn.cameForward(cra)
        #expect(turn.lender == nil, "nothing lent")
        _ = turn.touched(front: finder, helper: helper, at: 10)
        turn.cameForward(finder)
        #expect(turn.heir(topmost: nil) == finder)
        turn.cameForward(cra)
        #expect(turn.giveBack(active: true, topmost: nil) == .init(heir: cra, keysToWindow: false))
    }

    /// Giving the front to an app on the desktop just left would take the user back there.
    @Test func afterASpaceChangeTheFrontGoesToTheAppOnScreen() {
        var turn = PictureInPicturePinchTurn()
        _ = turn.touched(front: finder, helper: helper, at: 10)
        turn.spaceChanged()
        #expect(turn.heir(topmost: cra) == cra)
        #expect(turn.heir(topmost: nil) == finder, "an empty Space: nobody else to give it to")
        #expect(turn.giveBack(active: true, topmost: cra) == .init(heir: cra, keysToWindow: false),
                "the keyboard is that app's: the user left the window behind")
    }

    @Test func aSpaceChangeBeforeTheTouchDoesNotCount() {
        var turn = PictureInPicturePinchTurn()
        turn.spaceChanged()
        _ = turn.touched(front: finder, helper: helper, at: 10)
        #expect(turn.heir(topmost: cra) == finder)
    }

    @Test func linesComeBackAsTheyWereSent() {
        let lines: [PictureInPicturePinchLine] = [.touch(CGRect(x: -1200.5, y: 40, width: 618, height: 348)),
                                                  .magnify(phase: 4, by: -0.0123, at: CGPoint(x: 700.25, y: 1e-7)),
                                                  .returned]
        for line in lines { #expect(PictureInPicturePinchLine(line.text) == line) }
        for bad in ["", "touch 1 2 3", "touch 1 2 0 4", "magnify -1 0 0 0", "magnify 1 nan 0 0", "magnify 1 x 0 0", "other 1 2 3 4", "returned 1", "other"] {
            #expect(PictureInPicturePinchLine(bad) == nil, "\(bad)")
        }
    }
}
