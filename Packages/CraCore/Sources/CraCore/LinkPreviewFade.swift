/// When the link preview over the page (the address of the link under the pointer, bottom left) comes on screen and
/// goes, as Chrome's status bubble does (chrome/browser/ui/views/status_bubble_views.cc), which Arc's follows (#1811).
/// It comes up once the pointer has stayed on a link for 80 ms, each new link before then starting the wait again, and
/// fades in over 120 ms; off the links it waits 250 ms, a link coming back in that time keeping it up, then fades out
/// over 200 ms. So a sweep across a list of links shows it once, for the link the pointer stops on, and the gaps
/// between the links don't blink it out. Cra showed and hid it on every link and every gap.
///
/// The view tells it what happens (`show`, `hide`, its wait or fade ending) and does the `Step` it answers; times are
/// seconds on any clock that only goes forward.
public struct LinkPreviewFade: Equatable, Sendable {
    public static let showDelay = 0.08
    public static let hideDelay = 0.25
    public static let fadeIn = 0.12
    public static let fadeOut = 0.2

    public enum State: Equatable, Sendable {
        case hidden, waitingToShow, fadingIn, shown, waitingToHide, fadingOut
    }

    /// What the view does now. A wait or a fade replaces the one before it.
    public enum Step: Equatable, Sendable {
        case nothing
        /// Call `waitEnded` after this many seconds.
        case wait(Double)
        /// The wait running ends without its call.
        case cancelWait
        /// The preview's opacity goes from where it is to `to` over `over` seconds; then call `fadeEnded`.
        case fade(to: Double, over: Double)
        /// Off screen now, at no opacity.
        case hide
    }

    public private(set) var state: State = .hidden
    private var from = 0.0, to = 0.0, start = 0.0, duration = 0.0

    public init() {}

    /// On screen at all: fading in or out, shown, or shown and waiting to go.
    public var isOnScreen: Bool { state != .hidden && state != .waitingToShow }

    /// The opacity the preview has at `now`.
    public func opacity(at now: Double) -> Double {
        switch state {
        case .hidden, .waitingToShow: return 0
        case .shown, .waitingToHide: return 1
        case .fadingIn, .fadingOut:
            guard duration > 0 else { return to }
            let t = min(max((now - start) / duration, 0), 1)
            return from + (to - from) * t
        }
    }

    /// The pointer is on a link.
    public mutating func show(at now: Double) -> Step {
        switch state {
        case .hidden, .waitingToShow:
            state = .waitingToShow
            return .wait(Self.showDelay)
        case .waitingToHide:
            state = .shown
            return .cancelWait
        case .fadingOut:
            // Back the way it came, at the pace of a whole fade in.
            let o = opacity(at: now)
            return fade(.fadingIn, from: o, to: 1, over: Self.fadeIn * (1 - o), at: now)
        case .fadingIn, .shown:
            return .nothing
        }
    }

    /// The pointer is off the links.
    public mutating func hide(at now: Double) -> Step {
        switch state {
        case .shown:
            state = .waitingToHide
            return .wait(Self.hideDelay)
        case .fadingIn:
            let o = opacity(at: now)
            return fade(.fadingOut, from: o, to: 0, over: Self.fadeOut * o, at: now)
        case .waitingToShow:
            state = .hidden
            return .hide
        case .hidden, .waitingToHide, .fadingOut:
            return .nothing
        }
    }

    public mutating func waitEnded(at now: Double) -> Step {
        switch state {
        case .waitingToShow: return fade(.fadingIn, from: 0, to: 1, over: Self.fadeIn, at: now)
        case .waitingToHide: return fade(.fadingOut, from: 1, to: 0, over: Self.fadeOut, at: now)
        default: return .nothing
        }
    }

    public mutating func fadeEnded() -> Step {
        switch state {
        case .fadingIn:
            state = .shown
            return .nothing
        case .fadingOut:
            state = .hidden
            return .hide
        default:
            return .nothing
        }
    }

    private mutating func fade(_ next: State, from: Double, to: Double, over: Double, at now: Double) -> Step {
        state = next
        (self.from, self.to, start, duration) = (from, to, now, over)
        return .fade(to: to, over: over)
    }
}
