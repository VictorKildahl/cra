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
/// How far the fingers travel for the whole shrink isn't in a recording; Cra takes `fullTravel`, and a close
/// at `closeTravel`, Little Arc's address-bar swipe distance (LittleBarSwipe, #495).
public struct PeekSwipe: Sendable {
    /// Finger travel (points) used to scale gesture progress.
    public static let fullTravel: CGFloat = 100
    /// Finger travel to the right a swipe needs when it ends to close the Peek.
    public static let closeTravel: CGFloat = LittleBarSwipe.distance
    /// The card's scale at progress 1 and at −1 (a long swipe goes further: `progress`).
    public static let shrunkScale: CGFloat = 0.964
    public static let grownScale: CGFloat = 1.036
    /// How far the card's centre moves for the width it loses (to the right) or gains (to the left).
    public static let shrinkShift: CGFloat = 0.91
    public static let growShift: CGFloat = 0.90
    /// How far the button column moves the other way, for the card's width change.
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

    /// Where the card stops following the fingers one for one and starts to resist (progress).
    public static let resistanceStart = 0.8
    /// How much further it can go past `resistanceStart` however far the fingers travel (progress): it nears
    /// 1.6, × 0.942 or × 1.058, and never gets there.
    public static let resistanceRoom = 0.8

    /// 0 at rest, 1 at `shrunkScale` and −1 at `grownScale`, and beyond them as the fingers go on.
    ///
    /// One for one up to `resistanceStart`, then the card keeps following with growing resistance, each point of
    /// travel moving it less than the one before, as in Arc: giladgd's second recording of Arc (#944, #1728,
    /// 15 Dec 2026, 1 px per pt) has a 1231 pt card down to 1172 pt (× 0.953, progress 1.3) with the fingers still
    /// on the trackpad and up to 1293 (× 1.050, −1.4) swung back. Cra used to stop near 1 after about 100 pt.
    public var progress: Double {
        let raw = Double(travelX / Self.fullTravel)
        let magnitude = abs(raw)
        let excess = max(0, magnitude - Self.resistanceStart)
        let room = Self.resistanceRoom
        let resisted = min(magnitude, Self.resistanceStart) + room * excess / (room + excess)
        return raw < 0 ? -resisted : resisted
    }

    /// Two fingers touched (the scroll's `.mayBegin` or `.began`).
    public mutating func begin() {
        state = .undecided
        travelX = 0
        travelY = 0
    }

    /// One scroll event. `inverted` is the event's `isDirectionInvertedFromDevice` (natural scrolling), which
    /// gives the fingers' own direction back. Returns whether the card follows the fingers now.
    public mutating func move(dx: CGFloat, dy: CGFloat, inverted: Bool) -> Bool {
        guard state == .undecided || state == .tracking else { return false }
        let sign: CGFloat = inverted ? 1 : -1
        travelX += dx * sign
        travelY += dy * sign
        if state == .undecided {
            guard max(abs(travelX), abs(travelY)) > Self.slop else { return false }
            state = abs(travelX) > abs(travelY) * 1.2 && travelX > 0 ? .tracking : .ignored
        }
        return state == .tracking
    }

    /// The fingers let go (`cancelled`: the system took the gesture). Nil when the card never followed them.
    public mutating func end(cancelled: Bool = false) -> Outcome? {
        defer { state = .idle }
        guard state == .tracking else { return nil }
        return !cancelled && travelX >= Self.closeTravel ? .close : .settle
    }

    /// The card's scale at `progress`, on past ±1 where a long swipe takes it.
    public static func scale(at progress: Double) -> CGFloat {
        let p = CGFloat(progress)
        return p >= 0 ? 1 - (1 - shrunkScale) * p : 1 + (grownScale - 1) * -p
    }

    /// Where `card` (its resting frame, y up) is at `progress`.
    public static func card(_ card: CGRect, at progress: Double) -> CGRect {
        let s = scale(at: progress)
        let dw = card.width * (s - 1)
        let shift = -dw * (s < 1 ? shrinkShift : growShift)
        let w = card.width * s, h = card.height * s
        return CGRect(x: card.midX + shift - w / 2, y: card.midY - h / 2, width: w, height: h)
    }

    /// Where the button `column` beside `card` (both resting frames, y up) is at `progress`: the same size,
    /// moving against the card sideways, its top with the card's top. A column left of the card (not in Arc) keeps
    /// its gap to the card's left edge instead: moving against the card, it would be left behind as the card slides right.
    public static func column(_ column: CGRect, card: CGRect, at progress: Double) -> CGRect {
        let moved = Self.card(card, at: progress)
        if column.maxX <= card.minX { return column.offsetBy(dx: moved.minX - card.minX, dy: moved.maxY - card.maxY) }
        let dw = moved.width - card.width
        let dx = dw * (dw < 0 ? columnShrinkShift : columnGrowShift)
        return column.offsetBy(dx: dx, dy: moved.maxY - card.maxY)
    }

    /// The swipe's look at `progress`: the card's frame and the buttons' place, from their resting frames.
    public static func moment(card: CGRect, column: CGRect, at progress: Double) -> PeekLayout.Moment {
        .init(frame: Self.card(card, at: progress), sourceOpacity: 0, buttonsOpacity: 1,
              column: Self.column(column, card: card, at: progress))
    }

    /// The progress `t` seconds into settling back from `from`.
    public static func settling(from: Double, at t: Double) -> Double {
        from * (1 - PeekLayout.progress(t, delay: 0, duration: settleDuration, settleCurve))
    }
}
