import CoreGraphics
import CraCore
import Testing

/// The helper that takes a pinch over the Picture in Picture window while another app is in front (#2400).
struct PictureInPicturePinchHelperTests {
    private let helper: Int32 = 10, finder: Int32 = 20, cra: Int32 = 30

    @Test(.bug("https://github.com/crabrowser/cra/issues/2400"))
    func twoFingersOnTheWindowBringTheHelperForwardAndTheFrontGoesBack() {
        var turn = PictureInPicturePinchTurn()
        #expect(turn.remaining(at: 0) == nil, "nothing lent, nothing to give back")
        let asked1 = turn.touched(front: finder, helper: helper, at: 10)
        #expect(asked1, "no click needed")
        let asked2 = turn.touched(front: finder, helper: helper, at: 10.02)
        #expect(!asked2, "asked once while the activation lands")
        let asked3 = turn.touched(front: helper, helper: helper, at: 10.1)
        #expect(!asked3, "in front already")
        #expect(turn.lender == finder, "the helper is never its own lender")
        turn.pinched(at: 12)
        #expect(turn.remaining(at: 12.1)! > 0, "a long pinch keeps it in front")
        #expect(turn.remaining(at: 12.7) == 0)
        #expect(turn.heir(topmost: cra) == finder)
        turn.leftFront()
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

    /// Giving the front to an app on the desktop just left would take the user back there.
    @Test func afterASpaceChangeTheFrontGoesToTheAppOnScreen() {
        var turn = PictureInPicturePinchTurn()
        _ = turn.touched(front: finder, helper: helper, at: 10)
        turn.spaceChanged()
        #expect(turn.heir(topmost: cra) == cra)
        #expect(turn.heir(topmost: nil) == finder, "an empty Space: nobody else to give it to")
    }

    @Test func aSpaceChangeBeforeTheTouchDoesNotCount() {
        var turn = PictureInPicturePinchTurn()
        turn.spaceChanged()
        _ = turn.touched(front: finder, helper: helper, at: 10)
        #expect(turn.heir(topmost: cra) == finder)
    }

    @Test func linesComeBackAsTheyWereSent() {
        let lines: [PictureInPicturePinchLine] = [.touch(CGRect(x: -1200.5, y: 40, width: 618, height: 348)),
                                                  .magnify(phase: 4, by: -0.0123, at: CGPoint(x: 700.25, y: 1e-7))]
        for line in lines { #expect(PictureInPicturePinchLine(line.text) == line) }
        for bad in ["", "touch 1 2 3", "touch 1 2 0 4", "magnify -1 0 0 0", "magnify 1 nan 0 0", "magnify 1 x 0 0", "other 1 2 3 4"] {
            #expect(PictureInPicturePinchLine(bad) == nil, "\(bad)")
        }
    }
}
