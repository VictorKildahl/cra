/// Which way a scroll event over a sidebar list goes: to the list itself (down and up) or on to what holds it (across:
/// the Library's row of space cards, the window's space swipe). A trackpad gesture goes one way from its first event
/// that moves to its momentum's end, so a sideways swipe's events that happen to move more down than across (the
/// start, noise, the momentum running out) don't drop out of it: decided event by event, the list kept those and the
/// cards' row scrolled in jerks over the cards, smoothly above and below them (#1022). A mouse wheel has no gesture
/// and goes event by event.
public struct ScrollGestureAxis: Sendable {
    /// NSEvent's `phase` and `momentumPhase`, as far as this needs them.
    public enum Phase: Sendable { case none, mayBegin, began, stationary, changed, ended, cancelled }
    public enum Route: Sendable { case own, up }

    private var locked: Route?

    public init() {}

    public mutating func route(phase: Phase, momentum: Phase, dx: Double, dy: Double) -> Route {
        let moves = dx != 0 || dy != 0
        let byItself: Route = abs(dx) > abs(dy) ? .up : .own
        if phase != .none {
            // A new gesture decides afresh, on its first event that moves.
            if phase == .mayBegin || phase == .began { locked = nil }
            if locked == nil, moves { locked = byItself }
            return locked ?? .own
        }
        if momentum != .none {
            let route = locked ?? byItself
            if momentum == .ended || momentum == .cancelled { locked = nil }
            return route
        }
        return byItself
    }
}
