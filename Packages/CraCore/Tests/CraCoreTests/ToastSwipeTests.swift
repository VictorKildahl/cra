import CoreGraphics
import Testing
@testable import CraCore

@Suite struct ToastSwipeTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1966"))
    func aSwipeRightOrUpSendsTheToastAway() {
        var swipe = ToastSwipe()
        swipe.begin()
        do { let went = swipe.add(right: 10, up: 0); #expect(!went) }
        do { let went = swipe.add(right: 10, up: 0); #expect(!went) }
        do { let went = swipe.add(right: 10, up: 0); #expect(went) }
        swipe.begin()
        #expect(!swipe.dismisses)
        do { let went = swipe.add(right: 0, up: 30); #expect(went) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1966"))
    func towardThePageOrDownItStays() {
        var swipe = ToastSwipe()
        swipe.begin()
        do { let went = swipe.add(right: -80, up: 0); #expect(!went) }
        do { let went = swipe.add(right: 0, up: -80); #expect(!went) }
        // Back the other way in the same gesture: what went left counts against it.
        do { let went = swipe.add(right: 60, up: 0); #expect(!went) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1966"))
    func theFingersWayFollowsTheScrollSetting() {
        let natural = ToastSwipe.fingers(deltaX: 5, deltaY: -3, natural: true)
        #expect(natural.right == 5 && natural.up == 3)
        let classic = ToastSwipe.fingers(deltaX: 5, deltaY: -3, natural: false)
        #expect(classic.right == -5 && classic.up == -3)
    }
}
