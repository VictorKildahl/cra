import CoreGraphics
import Foundation

/// Arc's two-finger swipe that dismisses a Peek (GitHub #944, giladgd).
///
/// Over the page around the card (not the card itself, where the page scrolls), fingers moving to the right
/// take hold of the card: it shrinks and slides right as they go, and swinging them back left past where they
/// started makes it grow a little instead. Let go far enough to the right and the Peek closes the way it
/// always does, back into its link, from wherever the swipe left it; let go anywhere else and the card settles
/// back. A swipe that starts to the left does nothing.
///
/// Measured from the reporter's recording of Arc (1904 × 1152 px at 1 px per pt, ~53 fps, a 1290 × 1102 pt
/// card, 30 Nov 2026), with the card's edges and the Close glyph tracked frame by frame:
/// - shrinking, the card got down to 1254 pt wide (× 0.972) and its centre moved 26 pt right: 0.71 of the width
///   it lost. Growing, it got up to 1336 (× 1.036), its centre 37.5 pt left: 0.83 of the width it gained. Its
///   vertical centre stayed (the top moved 0.42 × the width change, as a scale about the centre gives).
/// - the button column doesn't scale, and moves the other way: 0.64 × the width change to the left as the card
///   shrank (the card slid over it, the card drawn on top), 0.78 × to the right as it grew; its top went with
///   the card's top.
/// - let go short of a close, the card went back in 0.19 s on an ease-out quadratic (0.20, 0.41, 0.54, 0.64,
///   0.78 … of the way a frame apart), a frame after the fingers' last move.
/// - let go shrunk (× 0.977, 0.19 s after a flick from rest), the Peek closed into the link it came from, the
///   page behind coming back, as any close does.
///
/// Victor's own recording of Arc (1728 × 1084 at 1 px per pt, 100 fps, a 1118 × 1059 pt card, 30 Nov 2026, 316
/// frames shrunk and 69 grown) went deeper: down to × 0.964 without closing, its centre moving 0.91 of the width
/// lost to the right and 0.90 of the width gained to the left; the rest (the grow, the settle in ~0.17 s, the
/// buttons under the card, the close into the link) as above. The card follows that recording; the buttons keep
/// the reporter's, which the second recording couldn't measure cleanly.
/// How far the fingers travel for it, when it closes and the haptic are Arc's own (Arc 1.177.0's swipe handler and card
/// layout, read by Aawegg on #1826): the card is tugged 0.06 pt per point of finger travel, moves by the tug and
/// scales by 1 − 0.001 × the tug, linearly, with no stop; the trackpad taps once as the travel crosses 152 pt moving
/// right; let go, it closes moving right (over 50 pt/s) past 75 pt, or still (under 50 pt/s) past 152 pt. The
/// recordings agree: × 0.964 is 600 pt of travel, and the tug is 0.89 of the width a 1118 pt card loses (0.91 / 0.90
/// measured).
public struct PeekSwipe: Sendable {
    /// Points the card is pulled for each point of finger travel (Arc's `contentTugAmount`, × 0.06).
    public static let tugPerPoint: CGFloat = 0.06
    /// The card's scale lost per point of tug.
    public static let scalePerTug: CGFloat = 0.001
    /// Finger speed (points a second) above which the fingers are moving, one way or the other.
    public static let flickSpeed: CGFloat = 50
    /// Travel to the right a swipe needs when it ends moving right to close the Peek.
    public static let flickCloseTravel: CGFloat = 75
    /// Travel to the right a swipe needs when it ends still to close the Peek; crossing it moving right taps the
    /// trackpad.
    public static let closeTravel: CGFloat = 152
    /// How far back the fingers' speed is read.
    public static let speedWindow: Double = 0.1
    /// How far the button column moves the other way, for the card's width change (the reporter's recording).
    public static let columnShrinkShift: CGFloat = 0.64
    public static let columnGrowShift: CGFloat = 0.78
    /// The way back when the swipe doesn't close it.
    public static let settleDuration: Double = 0.19
    public static let settleCurve = PeekLayout.Curve(1.0 / 3, 2.0 / 3, 2.0 / 3, 1)
    /// Travel before the swipe decides whether it is sideways (LittleBarSwipe's, the space swipe's 6 pt and 1.2×).
    static let slop: CGFloat = 6

    public enum State: Equatable, Sendable {
        /// No fingers down.
        case idle
        /// Fingers down, not yet clear which way.
        case undecided
        /// The card follows the fingers.
        case tracking
        /// Up and down, or to the left first: nothing, until the fingers lift.
        case ignored
    }

    public enum Outcome: Equatable, Sendable {
        /// The Peek closes, from where the swipe left it.
        case close
        /// The card goes back to its place.
        case settle
    }

    public private(set) var state: State = .idle
    /// Finger travel since the fingers touched, + to the right.
    public private(set) var travelX: CGFloat = 0
    private var travelY: CGFloat = 0

    public init() {}

    /// How far the card is pulled (points, + to the right): 0.06 of the fingers' travel.
    public var tug: CGFloat { travelX * Self.tugPerPoint }
    /// The last move crossed `closeTravel` moving right: the trackpad taps.
    public private(set) var crossedClose = false
    /// The way the fingers last went faster than `flickSpeed`: +1 right, −1 left, 0 not yet.
    public private(set) var direction = 0
    /// Recent travel and when (seconds), for the fingers' speed.
    private var samples: [(time: Double, x: CGFloat)] = []

    /// Two fingers touched (the scroll's `.mayBegin` or `.began`).
    public mutating func begin() {
        state = .undecided
        travelX = 0
        travelY = 0
        crossedClose = false
        direction = 0
        samples = []
    }

    /// One scroll event at `time` (seconds, the event's timestamp). `inverted` is the event's
    /// `isDirectionInvertedFromDevice` (natural scrolling), which gives the fingers' own direction back. Returns
    /// whether the card follows the fingers now.
    public mutating func move(dx: CGFloat, dy: CGFloat, inverted: Bool, at time: Double) -> Bool {
        crossedClose = false
        guard state == .undecided || state == .tracking else { return false }
        let sign: CGFloat = inverted ? 1 : -1
        let before = travelX
        travelX += dx * sign
        travelY += dy * sign
        samples.append((time, travelX))
        if let keep = samples.lastIndex(where: { time - $0.time >= Self.speedWindow }), keep > 0 { samples.removeFirst(keep) }
        let v = speed(at: time)
        if abs(v) > Self.flickSpeed { direction = v > 0 ? 1 : -1 }
        if state == .tracking, before < Self.closeTravel, travelX >= Self.closeTravel, direction > 0 { crossedClose = true }
        if state == .undecided {
            guard max(abs(travelX), abs(travelY)) > Self.slop else { return false }
            state = abs(travelX) > abs(travelY) * 1.2 && travelX > 0 ? .tracking : .ignored
        }
        return state == .tracking
    }

    /// The fingers' speed sideways at `time` (points a second, + to the right), over the last `speedWindow`: 0 when
    /// they haven't moved in that long.
    public func speed(at time: Double) -> CGFloat {
        guard let last = samples.last, time - last.time < Self.speedWindow,
              let first = samples.first, last.time - first.time > 0.001 else { return 0 }
        return (last.x - first.x) / CGFloat(last.time - first.time)
    }

    /// The fingers let go at `time` (`cancelled`: the system took the gesture). Nil when the card never followed
    /// them. Arc's: moving right past `flickCloseTravel`, or still past `closeTravel`, closes; anything else,
    /// moving left too, goes back.
    public mutating func end(at time: Double, cancelled: Bool = false) -> Outcome? {
        defer { state = .idle }
        guard state == .tracking, !cancelled else { return state == .tracking ? .settle : nil }
        let v = speed(at: time)
        if v > Self.flickSpeed { return travelX >= Self.flickCloseTravel ? .close : .settle }
        if abs(v) <= Self.flickSpeed { return travelX >= Self.closeTravel ? .close : .settle }
        return .settle
    }

    /// The card's scale at `tug`: 1 − 0.001 × the tug, growing when it's pulled left.
    public static func scale(tug: CGFloat) -> CGFloat { 1 - scalePerTug * tug }

    /// Where `card` (its resting frame, y up) is at `tug`: scaled about its centre and moved sideways by the tug.
    public static func card(_ card: CGRect, tug: CGFloat) -> CGRect {
        let s = scale(tug: tug)
        let w = card.width * s, h = card.height * s
        return CGRect(x: card.midX + tug - w / 2, y: card.midY - h / 2, width: w, height: h)
    }

    /// Where the button `column` beside `card` (both resting frames, y up) is at `tug`: the same size,
    /// moving against the card sideways, its top with the card's top.
    public static func column(_ column: CGRect, card: CGRect, tug: CGFloat) -> CGRect {
        let moved = Self.card(card, tug: tug)
        let dw = moved.width - card.width
        let dx = dw * (dw < 0 ? columnShrinkShift : columnGrowShift)
        return column.offsetBy(dx: dx, dy: moved.maxY - card.maxY)
    }

    /// The swipe's look at `tug`: the card's frame and the buttons' place, from their resting frames.
    public static func moment(card: CGRect, column: CGRect, tug: CGFloat) -> PeekLayout.Moment {
        .init(frame: Self.card(card, tug: tug), sourceOpacity: 0, buttonsOpacity: 1,
              column: Self.column(column, card: card, tug: tug))
    }

    /// The tug `t` seconds into settling back from `from`.
    public static func settling(from: CGFloat, at t: Double) -> CGFloat {
        from * CGFloat(1 - PeekLayout.progress(t, delay: 0, duration: settleDuration, settleCurve))
    }
}
