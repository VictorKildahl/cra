import CoreGraphics
import Foundation

/// Swiping into the Library: past the first space two fingers pull the Library in from the left,
/// in the Library they push it back out. Arc has this gesture (docs/arc-reverse-engineering.md,
/// "Swiping into the Library"), and Cra's moves as Arc 1.177's does, measured frame by frame on Victor's own Arc
/// (14 Dec 2026, 120 fps, the same synthetic swipes on all six pages): the Library follows the fingers at half
/// speed, 836 points of travel for the whole way whatever the page's width, so the wide Spaces page sweeps in
/// faster than the others; the sidebar widens with it, from its own width to the Library's, so it lands at the
/// Library's width with no resize after; past it the Library and the sidebar's edge rubber-band together.
/// The reveal is 0 on the space, 1 with the Library in, past 1 while it rubber-bands.
public enum LibrarySwipe {
    /// The space swipe's settle, which the Library's shares: Arc's PageSwipeController spring, critically damped
    /// at ω ≈ 30.6 rad/s (SwiftUI's response 0.205), within 1 % of its travel in about 0.2 s (docs/arc-reverse-
    /// engineering.md, "Swiping into the Library"). Cra settled on Dia's (perceptual duration 0.4 s), half as fast:
    /// in a side-by-side recording on #613 Arc's swipes settled in ~215 ms and Cra's took ~330 ms. Arc 1.177 settles
    /// every Library page on this curve frame for frame (0.90, 0.72, 0.53, 0.38, 0.27, 0.18, 0.12 of the way left at
    /// 60 Hz, 14 Dec 2026), the wide Spaces page too.
    public static let omega: CGFloat = 2 * .pi / CGFloat(response)
    /// The spring's response (SwiftUI's, a CASpringAnimation's perceptual duration): the window tint settles on it
    /// too, with the strip (it stayed on Dia's 0.4 s and trailed the sidebar after #613's first fix).
    public static let response: TimeInterval = 0.205
    /// Keep a partially closed Library's visible width when rebasing it onto the docked tab list.
    public struct PinStart {
        public let reveal: CGFloat
        public let widthCorrection: CGFloat

        public init(reveal: CGFloat, drawnWidth: CGFloat, base: CGFloat, library: CGFloat) {
            self.reveal = reveal
            widthCorrection = drawnWidth - LibrarySwipe.sidebarWidth(reveal: reveal, base: base, library: library)
        }

        public func remaining(at current: CGFloat) -> CGFloat {
            if current > reveal {
                return max(0, (1 - current) / max(0.001, 1 - reveal))
            }
            return min(1, max(0, current / max(0.001, reveal)))
        }
    }

    /// A release faster than this (reveals per second) goes its way whatever the position: Arc lets any release that
    /// is still moving go on, 80 points at about 200 a second included (0.24 reveals a second), while fingers that
    /// stopped 150 ms before lifting go by the position (`releaseSamples`), and after a 60 ms rest still went on.
    public static let flickSpeed: CGFloat = 0.15

    /// The fingers' travel (scrollingDeltaX points) for the whole way in or out, whatever the page's width: Arc 1.177
    /// on all six pages, 833 to 839 (rms under 0.004 of a reveal on every slow swipe, the 744 pt Spaces page
    /// included), as Arc 1.172's 834 a month before.
    public static let travelPerReveal: CGFloat = 836

    /// The reveal for `travel` points of finger movement (+ toward the Library) from `start`, the
    /// Library being `width` wide; nil once it is past the space on a swipe that counts from the
    /// space, which then heads for the next space. A swipe counts from the page it began on, or
    /// for one that caught the Library sliding, from the page the slide was `toward`: like a space
    /// swipe, the release makes the page it lands on the current one, so a quick second swipe out
    /// of the Library goes on to the next space. Out of the Library at rest it gives way.
    public static func reveal(from start: CGFloat, travel: CGFloat, width: CGFloat, toward: CGFloat? = nil) -> CGFloat? {
        let r = start + travel / travelPerReveal
        if r < 0 { return (toward ?? start) == 0 ? nil : -band(-r) }
        return r > 1 ? 1 + overshoot(travel: (r - 1) * travelPerReveal) / max(1, width) : r
    }

    /// The fingers' travel past the space for a swipe that left the Library from reveal `start`:
    /// what is left to page the spaces with.
    public static func travelPastSpace(from start: CGFloat, travel: CGFloat, width: CGFloat) -> CGFloat {
        travel + start * travelPerReveal
    }

    /// The space swipe's rubber band past the space (out of the Library at rest): AppKit's resistance curve, halved.
    static func band(_ x: CGFloat) -> CGFloat { (1 - 1 / (x * 0.55 + 1)) * 0.5 }

    /// How far (points) the open Library and the sidebar's edge go on past it for `travel` points more of the fingers:
    /// Arc 1.177, 732 points pushed past an open 417 pt Library, 81 frames, rms 0.5 pt; 0.08 pt per point at first,
    /// 44.5 pt at 720.
    public static func overshoot(travel: CGFloat) -> CGFloat {
        let reach: CGFloat = 185
        return reach * (1 - 1 / (0.08 * max(0, travel) / reach + 1))
    }

    /// The sidebar's width for reveal `r`: its own `base` width on the space, the Library's
    /// `library` width with the Library in, in proportion between, and past it as far as the Library has gone on (Arc).
    public static func sidebarWidth(reveal r: CGFloat, base: CGFloat, library: CGFloat) -> CGFloat {
        r > 1 ? library * r : base + (library - base) * max(0, r)
    }

    /// Where the Library (at its full width) sits for reveal `r`: in from the left, its right edge
    /// `library` points on for every `travelPerReveal` of the fingers, then riding the sidebar's
    /// edge while it rubber-bands. It comes in
    /// over the space's content, which stays put and recedes (`contentScale`, #942).
    public static func libraryX(reveal r: CGFloat, base: CGFloat, library: CGFloat) -> CGFloat {
        r <= 1 ? (r - 1) * library : sidebarWidth(reveal: r, base: base, library: library) - library
    }

    // MARK: The space's content under the Library (#942)
    //
    // Arc 1.17x, the reporter's recording on #942 (a 262 × 1114 pt crop of the sidebar, ~45 frames a second, read
    // frame by frame, 30 Nov 2026), checked against Cra's 1 Nov recording of Arc 1.171 (docs/arc-reverse-
    // engineering.md, "Swiping into the Library"): the Library slides in over the space's content, which stays
    // where it is and recedes under it. Its rows' pitch falls from 41.0 to 40.4, 40.2 and 39.9 pt as the Library's
    // edge comes 13 %, 19 % and 27 % of the way in (scale 0.987, 0.981, 0.974: 1 − 0.1 × reveal within 0.003 on
    // every frame), the point that stays put sitting near the Library's width across and the window's middle
    // down; its text fades from 5 % of the way in, 0.91, 0.84, 0.69 and 0.45 at 10, 13, 21 and 34 % (the rows'
    // ink summed over a fixed strip, so the scaling's blur doesn't count), gone a little past halfway. Back out
    // of the Library the same happens in reverse.

    /// How much the space's content has shrunk at reveal `r`: 0.9 with the Library in.
    public static func contentScale(reveal r: CGFloat) -> CGFloat { 1 - 0.1 * min(1, max(0, r)) }

    public enum ContentFade { case swipe, button }

    private static let contentFadeEnd: CGFloat = 0.5

    /// Both fades finish halfway through. The swipe follows the early samples from #942 and
    /// uses the remaining reveal from 35 % to 50 % to finish fading out.
    public static func contentAlpha(reveal r: CGFloat, fade: ContentFade = .swipe) -> CGFloat {
        let remaining = max(0, contentFadeEnd - r)
        if fade == .button { return min(1, remaining / contentFadeEnd) }

        let start: CGFloat = 0.05, tailStart: CGFloat = 0.35
        let measuredSpan: CGFloat = 0.525
        let early = 1 - max(0, r - start) / measuredSpan
        let atTailStart = 1 - (tailStart - start) / measuredSpan
        let tail = atTailStart * remaining / (contentFadeEnd - tailStart)
        return max(0, min(early, tail))
    }

    /// The point the space's content shrinks toward, in the sidebar column (y down): the Library's width across,
    /// the column's middle down.
    public static func contentAnchor(library: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: library, y: height / 2)
    }

    /// Where a point `p` of the space's content shows at reveal `r`, in the same space as `anchor`.
    public static func contentPoint(_ p: CGPoint, reveal r: CGFloat, anchor: CGPoint) -> CGPoint {
        let s = contentScale(reveal: r)
        return CGPoint(x: anchor.x + (p.x - anchor.x) * s, y: anchor.y + (p.y - anchor.y) * s)
    }

    /// The outgoing Space controls recede as one row. The Library has a
    /// separate row at its own, sliding origin; it is not the Space row moving back.
    public static func dockedWindowControls(reveal r: CGFloat, base: CGFloat, library: CGFloat,
                                            side: SidebarSide, windowWidth: CGFloat, detached: Bool = false,
                                            fade: ContentFade = .swipe)
        -> (offset: CGFloat, opacity: CGFloat) {
        let x = libraryX(reveal: r, base: base, library: library)
        if detached {
            let frame = CGRect(x: x, y: 0, width: library, height: 1)
            let bounds = CGRect(x: 0, y: 0, width: windowWidth, height: 1)
            return (side.place(frame, in: bounds).minX, r > 0 ? 1 : 0)
        }

        let width = sidebarWidth(reveal: r, base: base, library: library)
        let origin = side == .left ? 0 : windowWidth - width
        if let spaceOpacity = spaceTitleOpacity(reveal: r, base: base, fade: fade) {
            // The real buttons are hidden while the preview is drawn under the Library.
            return (origin, spaceOpacity)
        }
        let leading = CGFloat(TrafficLightLayout.leading)
        let opacity: CGFloat = side == .left ? 1 : min(1, max(0, 1 + x / leading))
        return (origin + x, base == 0 && r <= 0 ? 0 : opacity)
    }

    /// The outgoing row and tabs use the same fade, in either direction.
    public static func spaceTitleOpacity(reveal r: CGFloat, base: CGFloat,
                                         fade: ContentFade = .swipe) -> CGFloat? {
        base > 0 && r < contentFadeEnd ? contentAlpha(reveal: r, fade: fade) : nil
    }

    /// How far the Library's rail stretches back toward the column's leading edge at reveal `r`. Past the Library
    /// (the rubber band) Arc's rail flexes: its buttons go with the pages, but its panel stays against the window's
    /// edge and widens, where Cra's went along with them and left a gap (#942, the reporter's second recording: 48 pt
    /// of overscroll moved the Media label, the grid and the panel's right edge 48 pt and its left edge none).
    public static func railStretch(reveal r: CGFloat, base: CGFloat, library: CGFloat) -> CGFloat {
        max(0, libraryX(reveal: r, base: base, library: library))
    }

    /// The detent page a Library reveal counts as for PageDetentHaptics: the first space's, so the swipe into the
    /// Library and back out ticks nowhere ("there shouldn't be haptic feedback on the trackpad during that
    /// gesture", #942), while a swipe that goes on to the next space still ticks there.
    public static func detentPage(reveal r: CGFloat) -> Int { 0 }

    /// What a sideways swipe over the sidebar pages between in a window.
    public enum Pages: Equatable, Sendable {
        /// The spaces, and the Library before the first one.
        case spacesAndLibrary
        /// The first space is the left edge of the strip.
        case spacesOnly
        /// The window's one space and the Library before it: an incognito window, which Arc lets swipe into its
        /// Library too (#942), never onto the normal windows' spaces.
        case libraryOnly
        /// Nothing: a Blank Window, incognito without the Library, or with Swipe between spaces off (#1003).
        case none

        public var includesLibrary: Bool { self == .spacesAndLibrary || self == .libraryOnly }
    }

    /// `swipeOff`: Settings' "Swipe between spaces" is off (#1003, not in Arc): a sideways swipe over the sidebar pages
    /// nothing, as in a Blank Window, so a Magic Mouse's sideways drift can't switch spaces or profiles.
    /// A Library opened by command can still be swiped closed when its button is hidden.
    public static func pages(incognito: Bool, blank: Bool, swipeOff: Bool = false,
                             hideLibrary: Bool = false, libraryVisible: Bool = false) -> Pages {
        if blank || swipeOff { return .none }
        if hideLibrary && !libraryVisible { return incognito ? .none : .spacesOnly }
        return incognito ? .libraryOnly : .spacesAndLibrary
    }

    // MARK: From a hidden sidebar
    //
    // Arc 1.173.1, a 120 Hz, 2x screen recording read frame by frame, 18 Nov 2026 (a 250 pt
    // sidebar out over the page, a 405 pt Library): the same swipe on the first space brings the
    // Library in docked. It slides in from the window's edge under the floating sidebar and pushes
    // the page before it, at its full width, while the floating sidebar goes back out the way it
    // came, two points for every three the page moves (ratio 1.43 to 1.53 over 12 frames). It lands
    // as the Library does from a docked sidebar, and leaving it by a swipe slides it back out to a
    // hidden sidebar, without the floating one in between.

    /// A swipe toward the Library may start in a floating sidebar that is out, on the first space.
    public static func startsFromHiddenSidebar(floatingShown: Bool, onFirstSpace: Bool) -> Bool {
        floatingShown && onFirstSpace
    }

    /// Keep the measured pace when it takes the whole floating sidebar offscreen.
    /// On a wider sidebar, use the distance it needs to clear the window by the time the Library lands.
    public static func floatingRetreat(reveal r: CGFloat, library: CGFloat, hideTravel: CGFloat) -> CGFloat {
        max(0, r) * max(library / 1.5, hideTravel)
    }

    /// The page card's leading edge at reveal `r`: against the Library's edge, and never nearer
    /// the window's than its own `inset`, where it rests with the sidebar hidden.
    public static func pageEdgeFromHidden(reveal r: CGFloat, library: CGFloat, inset: CGFloat) -> CGFloat {
        max(inset, sidebarWidth(reveal: r, base: 0, library: library))
    }

    // MARK: The Library button
    //
    // Arc slides the Library in when its button (or ⇧⌘L) opens it and out when the button or the Library's back
    // arrow leaves it, on the swipe's motion, from a hidden sidebar too: in from the window's edge under the
    // floating sidebar, and out to the hidden sidebar with no tab list on the way (#726, the reporter's recording of
    // Arc: one eased-out motion of about 320 ms either way).

    /// Where the sidebar is when the button is pressed.
    public enum ButtonSidebar: Equatable, Sendable {
        /// Docked beside the page, the Library's own or the tab list's.
        case docked
        /// Hidden, its floating panel out over the page or not.
        case hidden
        /// None to slide beside: a page full screen for its own (a video's).
        case none
    }

    /// How the button moves the Library.
    public enum ButtonMotion: Equatable, Sendable {
        /// The swipe's spring to reveal 0 or 1 in the docked sidebar, from where it shows.
        case slide(to: CGFloat)
        /// In from the window's edge under the floating sidebar, landing docked.
        case slideFromHidden
        /// At once.
        case show
        case close
    }

    /// The Library button, ⇧⌘L and the Library's back arrow. A swipe in progress keeps the fingers in charge: the
    /// button lands it at once.
    public static func buttonMotion(opening: Bool, sidebar: ButtonSidebar, swiping: Bool) -> ButtonMotion {
        guard !swiping else { return opening ? .show : .close }
        switch sidebar {
        case .docked: return .slide(to: opening ? 1 : 0)
        case .hidden: return opening ? .slideFromHidden : .close
        case .none: return opening ? .show : .close
        }
    }

    /// Where a released swipe settles: a flick goes its way, else past halfway opens.
    /// `velocity` is in reveals per second, + toward the Library.
    public static func target(reveal r: CGFloat, velocity: CGFloat) -> CGFloat {
        abs(velocity) > flickSpeed ? (velocity > 0 ? 1 : 0) : (r > 0.5 ? 1 : 0)
    }

    /// Release velocity in reveals per second from the last moments' `(time, delta)` samples.
    public static func velocity(samples: [(time: TimeInterval, dx: CGFloat)], width: CGFloat) -> CGFloat {
        guard let first = samples.first, let last = samples.last, last.time - first.time > 0.004 else { return 0 }
        return samples.reduce(0) { $0 + $1.dx } / CGFloat(last.time - first.time) / travelPerReveal
    }

    /// The samples that still count when the fingers lift at `lift`: the last 80 ms before it. A trackpad sends
    /// nothing while the fingers rest, so without the lift's time a pause before lifting kept the movement before it
    /// and flicked (Arc: a 60 ms pause still goes on, a 150 ms one goes by the position).
    public static func releaseSamples(_ samples: [(time: TimeInterval, dx: CGFloat)], liftedAt lift: TimeInterval)
        -> [(time: TimeInterval, dx: CGFloat)] {
        samples.filter { lift - $0.time <= 0.08 } + [(lift, 0)]
    }

    /// The settle `t` seconds after release from reveal `r` moving at `velocity` reveals per second.
    public static func settle(from r: CGFloat, velocity: CGFloat, to target: CGFloat, at t: CGFloat) -> CGFloat {
        let x0 = r - target
        return target + (x0 + (velocity + omega * x0) * t) * exp(-omega * t)
    }

    /// The settle's speed `t` seconds after release, in reveals per second, so a settle can turn
    /// around without a jolt.
    public static func settleVelocity(from r: CGFloat, velocity: CGFloat, to target: CGFloat, at t: CGFloat) -> CGFloat {
        (velocity - omega * (velocity + omega * (r - target)) * t) * exp(-omega * t)
    }

    /// The settle has come to rest: within a quarter point of `target` and nearly still.
    public static func isSettled(from r: CGFloat, velocity: CGFloat, to target: CGFloat, at t: CGFloat, width: CGFloat) -> Bool {
        let x = settle(from: r, velocity: velocity, to: target, at: t)
        let speed = abs(x - settle(from: r, velocity: velocity, to: target, at: t - 0.01)) * 100 * width
        return abs(x - target) * width < 0.25 && speed < 5
    }
}

/// When a settle's time starts: at the first frame it draws, as if it had begun one frame before (#613). A release
/// switches the space, which can keep the main thread from drawing for a frame or two; a spring timed from the
/// release had run that long when it first drew, so the strip stood still for a frame and then jumped (25 to 46
/// points in one frame on the reporter's recording), where Arc's picks up speed from where the fingers left it.
public struct SettleClock: Sendable, Equatable {
    /// When the settle was asked for, and when its time counts from once it has drawn.
    public let started: TimeInterval
    public private(set) var origin: TimeInterval?

    public init(started: TimeInterval) { self.started = started }

    /// The settle's time for the frame shown at `frame` (a display link's target timestamp), `interval` apart.
    public mutating func elapsed(atFrame frame: TimeInterval, interval: TimeInterval) -> TimeInterval {
        if origin == nil { origin = frame - max(0, min(interval, frame - started)) }
        return max(0, frame - origin!)
    }

    /// The settle's time now, outside a frame (turning it around): none before it has drawn.
    public func elapsed(now: TimeInterval) -> TimeInterval {
        origin.map { max(0, now - $0) } ?? 0
    }
}
