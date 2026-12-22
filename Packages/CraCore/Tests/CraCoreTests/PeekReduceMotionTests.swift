import CoreGraphics
import CraCore
import Testing

/// With Reduce Motion on a Peek fades where it is: no travel out of its link or back into it.
struct PeekReduceMotionTests {
    private let link = CGRect(x: 40, y: 300, width: 120, height: 18), card = CGRect(x: 200, y: 20, width: 900, height: 700)

    @Test func itOpensAtItsPlaceAndFadesIn() {
        let d = PeekLayout.openDuration(reduceMotion: true)
        let moments = (0...20).map { PeekLayout.opening(from: link, to: card, at: d * Double($0) / 20, reduceMotion: true) }
        #expect(moments.allSatisfy { $0.frame == card })
        #expect(moments.first?.cardOpacity == 0 && moments.last?.cardOpacity == 1)
        #expect(moments.last?.buttonsOpacity == 1)
        #expect(zip(moments, moments.dropFirst()).allSatisfy { $0.cardOpacity <= $1.cardOpacity })
    }

    @Test(arguments: [false, true])
    func itClosesWhereItIsAndFadesAway(swiped: Bool) {
        // A swipe left it narrower, with its buttons half gone: it fades from there.
        let held = PeekLayout.Moment(frame: swiped ? card.insetBy(dx: 30, dy: 20) : card, sourceOpacity: 0, buttonsOpacity: swiped ? 0.5 : 1,
                                     column: swiped ? CGRect(x: 1110, y: 500, width: 32, height: 120) : nil)
        for target in [PeekLayout.CloseTarget.link(link), .area(card.insetBy(dx: -40, dy: -40))] {
            let d = PeekLayout.closeDuration(to: target, swiped: swiped, reduceMotion: true)
            let moments = (0...20).map { PeekLayout.closing(from: held, to: target, swiped: swiped, at: d * Double($0) / 20, reduceMotion: true) }
            #expect(moments.first == held)
            #expect(moments.allSatisfy { $0.frame == held.frame && $0.column == held.column })
            #expect(moments.last?.cardOpacity == 0 && moments.last?.buttonsOpacity == 0)
        }
    }

    @Test func withoutItArcsMotionIsAsItWas() {
        #expect(PeekLayout.openDuration(reduceMotion: false) == PeekLayout.openDuration)
        #expect(PeekLayout.opening(from: link, to: card, at: 0).frame == link)
        #expect(PeekLayout.closeDuration(to: .link(link), swiped: false) == 0.16)
    }
}
