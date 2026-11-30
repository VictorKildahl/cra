import CraCore
import Testing

/// A card's list on Library ▸ Spaces sends a sideways gesture on to the cards' row. It decided event by event, and a
/// trackpad's sideways swipe has events that move more down than across (the start, noise, the momentum's end): the
/// list kept those, so the row scrolled in jerks over the cards and smoothly above and below them (#1022).
struct ScrollGestureAxisTests {
    typealias A = ScrollGestureAxis

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1022"))
    func aSidewaysGestureGoesOnWholeMomentumIncluded() {
        var axis = A()
        let gesture: [(A.Phase, A.Phase, Double, Double)] = [
            (.mayBegin, .none, 0, 0), (.began, .none, -6, 1), (.changed, .none, -1, 2), (.changed, .none, -8, 0),
            (.changed, .none, 0, 1), (.ended, .none, 0, 0), (.none, .began, -5, 0), (.none, .changed, -1, 2), (.none, .ended, 0, 0),
        ]
        let routes = gesture.map { axis.route(phase: $0.0, momentum: $0.1, dx: $0.2, dy: $0.3) }
        #expect(routes.dropFirst() .allSatisfy { $0 == .up }, "every event after the first that moves goes to the row")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1022"))
    func aDownwardGestureStaysWithTheList() {
        var axis = A()
        let routes = [(A.Phase.began, 0.0, 5.0), (.changed, 3, 1), (.changed, 0, 6), (.ended, 0, 0)]
            .map { axis.route(phase: $0.0, momentum: .none, dx: $0.1, dy: $0.2) }
        #expect(routes.allSatisfy { $0 == .own }, "a stray sideways event mid-scroll doesn't jump to the row")
        // The next gesture decides afresh.
        #expect(axis.route(phase: .began, momentum: .none, dx: -7, dy: 0) == .up)
    }

    /// A mouse wheel has no gesture: each event goes by itself (Shift turns it sideways).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1022"))
    func aMouseWheelGoesEventByEvent() {
        var axis = A()
        #expect(axis.route(phase: .none, momentum: .none, dx: -10, dy: 0) == .up)
        #expect(axis.route(phase: .none, momentum: .none, dx: 0, dy: 10) == .own)
    }
}
