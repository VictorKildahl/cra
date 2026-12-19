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

    @Test func downSidewaysAndScrollsFromElsewhereLeaveIt() {
        var swipe = ToastSwipe()
        let elsewhere = swipe.move(dx: 0, dy: -50, inverted: true)
        swipe.begin()
        let down = swipe.move(dx: 0, dy: 50, inverted: true)
        swipe.begin()
        let sideways = swipe.move(dx: 40, dy: -20, inverted: true)
        swipe.begin()
        swipe.end()
        let momentum = swipe.move(dx: 0, dy: -50, inverted: true)
        #expect([elsewhere, down, sideways, momentum] == [false, false, false, false])
    }
}
