import CraCore
import Foundation
import Testing

struct ToastSwipeTests {
    @Test(arguments: [true, false]) func fingersUpSendItAwayOnce(inverted: Bool) {
        let up: CGFloat = inverted ? -1 : 1
        var swipe = ToastSwipe()
        swipe.begin()
        let first = swipe.move(dx: 0, dy: 10 * up, inverted: inverted)
        let second = swipe.move(dx: 2, dy: 6 * up, inverted: inverted)
        let third = swipe.move(dx: 0, dy: 20 * up, inverted: inverted)
        #expect([first, second, third] == [false, true, false])
    }

    @Test func downTowardThePageAndScrollsFromElsewhereLeaveIt() {
        var swipe = ToastSwipe()
        let elsewhere = swipe.move(dx: 0, dy: -50, inverted: true)
        swipe.begin()
        let down = swipe.move(dx: 0, dy: 50, inverted: true)
        swipe.begin()
        // Toward the page's middle (left) more than up: it stays.
        let sideways = swipe.move(dx: -40, dy: -20, inverted: true)
        swipe.begin()
        swipe.end()
        let momentum = swipe.move(dx: 0, dy: -50, inverted: true)
        #expect([elsewhere, down, sideways, momentum] == [false, false, false, false])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1966"))
    func aSwipeTowardTheEdgeOrUpSendsTheToastAway() {
        var swipe = ToastSwipe()
        swipe.begin()
        let first = swipe.move(right: 8, up: 0)
        let second = swipe.move(right: 8, up: 0)
        let after = swipe.move(right: 8, up: 0)
        #expect([first, second, after] == [false, true, false])
        swipe.begin()
        let up = swipe.move(right: 0, up: 30)
        #expect(up)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1966"))
    func towardThePageOrDownItStays() {
        var swipe = ToastSwipe()
        swipe.begin()
        let left = swipe.move(right: -80, up: 0)
        let down = swipe.move(right: 0, up: -80)
        // Back the other way in the same gesture: what went left counts against it.
        let back = swipe.move(right: 60, up: 0)
        #expect([left, down, back] == [false, false, false])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1966"))
    func theFingersWayFollowsTheScrollSetting() {
        let natural = ToastSwipe.fingers(deltaX: 5, deltaY: -3, natural: true)
        #expect(natural.right == 5 && natural.up == 3)
        let classic = ToastSwipe.fingers(deltaX: 5, deltaY: -3, natural: false)
        #expect(classic.right == -5 && classic.up == -3)
        // Natural scrolling, fingers right: the toast goes.
        var swipe = ToastSwipe()
        swipe.begin()
        let right = swipe.move(dx: 20, dy: 0, inverted: true)
        #expect(right)
    }
}
