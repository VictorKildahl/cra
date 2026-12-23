import CoreGraphics
import Foundation

/// Where the pointer brings the hidden sidebar out and where it lets it go. Both the shell's
/// tracking area and the floating panel's pointer poll use the same window-local boundaries.
public enum FloatingSidebarGeometry {
    /// The hidden sidebar comes out over the whole 10 pt margin left of the page and from just
    /// outside the window (2–4 pt, as in Arc). Arc 1.170's own strip is 5 pt (measured 29 Oct:
    /// out at 1–5 pt, not at 6 or 9 pt); the full margin is a deliberate choice, easier to hit.
    public static let revealInside: CGFloat = 10
    /// Edge to edge there is no margin: the strip over the page is Arc's 5 pt.
    public static let revealInsideEdgeToEdge: CGFloat = 5
    public static let revealOutside: CGFloat = 4
    /// How far inside the window the floating sidebar rests, on every side. Arc 1.172.2 (11 Nov 2026,
    /// GitHub #350, 1x frames): a 264 pt sidebar from x 5.5 to 269.5, its top at 5.5; 5 pt in full screen
    /// (10 Nov, #315). Cra's rested 8 pt in, so the reveal's swing uncovered the page left of it.
    public static let margin: CGFloat = 5
    /// The floating sidebar's corner radius, Arc's.
    public static let cornerRadius: CGFloat = 12

    /// How far inside the window the floating sidebar rests at a page margin (Settings ▸ General ▸ Pages ▸
    /// Margin, Ideas #366; not in Arc): Arc's `margin`, or the page card's own inset where that is nearer the
    /// window's edge. It rested 5 pt in at every margin, so at a 4 pt one a 1 pt strip of the page showed
    /// between the window's rim and the sidebar, left of it, above it and below it, and at 1 pt a 4 pt one.
    /// Where the card fills the window (edge to edge, full screen with the sidebar hidden) it is Arc's 5 pt.
    public static func rest(pageMargin: Double, fillsWindow: Bool) -> CGFloat {
        fillsWindow ? margin : min(margin, CGFloat(PageMargin.clamped(pageMargin)))
    }

    /// The floating sidebar's corner radius over a page card `cardInset` in from the window's edges with
    /// corners of `cardRadius`, the sidebar resting `rest` in. At a narrow margin the card's corners follow the
    /// window's (`PageMargin.cardRadius`) and the sidebar stands on the card's edge, so its corner is the card's,
    /// the two outlines one: Arc's 12 pt cut inside the card's 8 at a 4 pt margin in a 12 pt window corner and left
    /// a wedge of the page in each corner, and in a 16 pt one (macOS 26) the card's are 15, 14 and 13 pt at 1, 2 and
    /// 3 pt, where the squarer 12 reached up to 1.2 pt past them into the rim and at 1 pt past the window's own
    /// outline, which cut it off. Inside the card's edge it is Arc's 12 pt, or less where the card's corner would
    /// show round it: that stays under the sidebar's while their arcs' centres are no further apart than the radii
    /// differ, (cardInset - rest) · (2 + √2) more than the card's, in whole points. A card that fills the window
    /// has no corner there to cover.
    public static func cornerRadius(rest: CGFloat, cardInset: CGFloat, cardRadius: CGFloat) -> CGFloat {
        guard cardInset >= rest else { return cornerRadius }
        guard cardInset > rest else { return cardRadius }
        return min(cornerRadius, (cardRadius + (cardInset - rest) * (2 + 2.0.squareRoot())).rounded(.down))
    }
    /// The floating sidebar's corners one by one (#2275, after #1819; not in Arc): on macOS 27 a window by a rounded
    /// screen corner rounds that corner more, and the page card's corner there follows it. The sidebar's corner resting in
    /// that window corner (`sidebar` in `bounds`, the window's, y up; no further than `rest` from both its edges) rounds as
    /// much more than its own `radius` as the window's corner rounds more than the window's own round, so it stays
    /// concentric with it as `radius` is with the window's usual corner. Every other corner keeps `radius`, so a window
    /// with one radius (every window up to macOS 26) changes nothing.
    public static func corners(radius: CGFloat, window: WindowCorners, sidebar: CGRect, in bounds: CGRect, rest: CGFloat) -> WindowCorners {
        let own = window.least
        return window.meeting(sidebar, in: bounds, within: Double(rest)).map { Double(radius) + ($0 - own) }
    }
    /// How far past the sidebar the pointer may go before it leaves. Arc 1.172.1 (120 fps, 9 Nov 2026,
    /// GitHub #293) keeps a 264 pt sidebar out until x ≈ 345, 81 pt past its width; Cra let go 32 pt past
    /// it, so a hand drifting off the sidebar's edge sent it away and back.
    public static let leaveSlack: CGFloat = 76
    /// How much narrower than the sidebar the zone beside the window is (#350: ~256 pt for 264).
    public static let offEdgeShortfall: CGFloat = 8
    /// How long the pointer stays in the strip before the sidebar comes out. Arc moves ~150 ms after the
    /// pointer arrives (its own reaction takes ~35 ms of that), and an edge brushed for 86 ms doesn't
    /// reveal at all (GitHub #293). Cra revealed on the first sample, so passing the edge made it flicker.
    public static let revealDwell: TimeInterval = 0.1
    /// The strip's wait: Arc's `revealDwell`, or none with Settings ▸ General ▸ "Show the hidden sidebar without waiting"
    /// (GitHub #1229, Cra's own, as Zen's default), where the sidebar comes out as the pointer reaches the strip.
    public static func revealWait(atOnce: Bool) -> TimeInterval { atOnce ? 0 : revealDwell }
    /// How long a pointer thrown past the left edge rests out there before the sidebar comes out, and
    /// the longest one that keeps moving waits. Arc 1.172.2 (120 fps, 11 Nov 2026, GitHub #350) starts
    /// 135–160 ms after the pointer's last move, and 218–227 ms after it crossed the edge when it keeps
    /// moving, at 100 to 1500 pt/s alike. Only the 30 Hz poll sees the pointer out there, so these are
    /// three and five of its looks after the first: at 0.1 s and 0.17 s a look that came a millisecond
    /// early cost one more, and Cra ran 20–30 ms behind Arc (144–195 ms and 252–258 ms).
    public static let offEdgeRest: TimeInterval = 0.085
    public static let offEdgeLongestWait: TimeInterval = 0.15

    /// How far past its resting place the reveal swings the sidebar, in points: Arc's ~4 pt
    /// (`FloatingSidebarSpring`). With the sidebar resting `margin` in, its left edge stays short of
    /// the page, which starts 10 pt in.
    public static func revealOvershoot(sidebarWidth: CGFloat) -> CGFloat {
        let travel = Double(sidebarWidth + margin)
        return CGFloat(FloatingSidebarSpring.reveal(travel: travel).overshoot * travel)
    }

    /// Whether the pointer may bring the sidebar out at all: the sidebar is hidden, or a page is in full
    /// screen over it. Arc 1.172.1 brings it out over a full-screen element (a video) as well (offline
    /// copy, 10 Nov 2026, GitHub #315); Cra left it in. A sidebar shown beside the page is out of sight
    /// while the page is full screen, so it comes out then too (inferred, not measured).
    public static func mayReveal(sidebarShown: Bool, pageFullscreen: Bool) -> Bool {
        !sidebarShown || pageFullscreen
    }

    /// Whether the pointer at the window's edge may bring the hidden sidebar out. Not while Capture (⇧⌘2) is up
    /// over the page: its selection runs right to the edge, and the sidebar would cover what is being taken. It
    /// comes out again once the capture is done or called off (GitHub #1583). Nor while a sheet is up on the window:
    /// Arc's stays away at the edge until the question is answered (#1841). ⌘S still brings it out.
    public static func pointerMayReveal(capturing: Bool, sheetOpen: Bool = false) -> Bool {
        !capturing && !sheetOpen
    }

    /// The strip at the window's edge on the sidebar's side (the left one in Arc).
    /// On the right everything below sees the point in a mirror (SidebarSide, #464).
    /// The strip takes the page margin (Ideas #366, `PageMargin.revealInside`): Arc's 10 pt by default.
    public static func shouldReveal(at point: CGPoint, in bounds: CGRect, edgeToEdge: Bool = false, side: SidebarSide = .left,
                                    pageMargin: Double = PageMargin.arc) -> Bool {
        let point = side.place(point, in: bounds)
        let inside = CGFloat(PageMargin.revealInside(margin: pageMargin, fillsWindow: edgeToEdge))
        return point.y >= bounds.minY && point.y <= bounds.maxY
            && point.x >= bounds.minX - revealOutside && point.x <= bounds.minX + inside
    }

    /// Beside the window, left of its edge: where a pointer thrown past the edge lands (GitHub #350).
    /// Arc 1.172.2 (11 Nov 2026, a 264 pt sidebar): out with the pointer 250 pt left of the window, not
    /// at 270, and a sidebar that is out leaves at 252–257, so the zone is ~8 pt narrower than the
    /// sidebar. Arc's zone sits ~24 pt lower than its window (from ~32 pt under the top to
    /// ~17 pt under the bottom); Cra's is the window's own height.
    public static func isOffLeftEdge(_ point: CGPoint, in bounds: CGRect, sidebarWidth: CGFloat, side: SidebarSide = .left) -> Bool {
        let point = side.place(point, in: bounds)
        return point.y >= bounds.minY && point.y <= bounds.maxY
            && point.x < bounds.minX - revealOutside && point.x >= bounds.minX - (sidebarWidth - offEdgeShortfall)
    }

    public static func shouldHide(at point: CGPoint, in bounds: CGRect, sidebarWidth: CGFloat,
                                  pressedMouseButtons: Int, edgeToEdge: Bool = false, side: SidebarSide = .left,
                                  pageMargin: Double = PageMargin.arc) -> Bool {
        // Window movement can put the pointer outside the panel briefly. Preserve
        // the active drag/context gesture; the next released-pointer check dismisses.
        guard pressedMouseButtons == 0, !shouldReveal(at: point, in: bounds, edgeToEdge: edgeToEdge, side: side, pageMargin: pageMargin) else { return false }
        // A sidebar that is out stays out while the pointer is beside the window, as in Arc (#350).
        guard !isOffLeftEdge(point, in: bounds, sidebarWidth: sidebarWidth, side: side) else { return false }
        let point = side.place(point, in: bounds)
        return !bounds.contains(point) || point.x > bounds.minX + sidebarWidth + margin + leaveSlack
    }
}

/// The wait before a hidden sidebar comes out: the pointer has to stay in the reveal strip for
/// `FloatingSidebarGeometry.revealDwell`; leaving it starts the wait over (GitHub #293).
/// The sidebar went away under a pointer that didn't move: a two-finger swipe out of the Library, or
/// ⇧⌘L / Esc out of a Library that a hidden sidebar opened (GitHub #635). The pointer can be resting in the
/// edge strip then, and the strip's wait brought the floating sidebar straight back out, a flash of the
/// sidebar over the page. Arc's strip needs the pointer to move inside it (1.171, 2 Nov 2026: "a pointer
/// jump into the strip does not reveal; a few points of movement inside it does"), so the strip waits for
/// the pointer to move from where it was.
public enum FloatingSidebarStillPointer {
    /// Less than a point either way is the same place (the window server rounds what it reports).
    public static let slop: CGFloat = 1

    public static func moved(from start: CGPoint, to p: CGPoint) -> Bool {
        abs(p.x - start.x) >= slop || abs(p.y - start.y) >= slop
    }
}

public struct FloatingSidebarRevealDwell {
    public private(set) var since: TimeInterval?
    /// How long the pointer stays in the strip: `FloatingSidebarGeometry.revealWait(atOnce:)` (GitHub #1229).
    public var wait: TimeInterval = FloatingSidebarGeometry.revealDwell

    public init() {}

    /// When the wait in the strip is over, so the sidebar can look then and not at the 30 Hz timer's next look,
    /// up to ~43 ms later for a pointer resting in the strip (GitHub #1229).
    public var due: TimeInterval? { since.map { $0 + wait } }

    /// One pointer sample: true once the pointer has been in the strip long enough.
    public mutating func sample(inStrip: Bool, at now: TimeInterval) -> Bool {
        guard inStrip else { since = nil; return false }
        if since == nil { since = now }
        // Against the time handed back as `due`, so a look at that time is never a hair too early.
        return now >= due!
    }

    public mutating func reset() { since = nil }
}

/// A pointer thrown past the window's left edge brings the hidden sidebar out too (GitHub #350):
/// without it, a hand that overshot a window standing clear of the screen's edge got nothing.
///
/// Arc 1.172.2 (11 Nov 2026, pointer driven at 120 fps): the pointer has to come out of the window.
/// One that arrives beside it from above, from below or from further left brings nothing out,
/// however long it stays and moves there. Out there, the sidebar starts ~150 ms after the pointer
/// comes to rest, and ~222 ms after it crossed the edge when it keeps moving; one that is back over
/// the page before that (out 40 pt and in again within 30 ms) shows nothing.
public struct FloatingSidebarOffEdge {
    public enum Step: Equatable, Sendable {
        /// Not beside the window, or it didn't come from the window.
        case away
        /// Out there, waiting to rest.
        case waiting
        case reveal
    }

    /// Whether the last sample was over the window or in its edge strip: only from there does
    /// leaving count.
    private var fromWindow = false
    /// When the pointer went off the edge, and when it last moved out there.
    private var since: TimeInterval?
    private var moved: TimeInterval = 0
    private var last: CGPoint = .zero

    public init() {}

    /// One pointer sample, in the shell's coordinates.
    public mutating func sample(_ point: CGPoint, in bounds: CGRect, sidebarWidth: CGFloat, side: SidebarSide = .left,
                                at now: TimeInterval) -> Step {
        let off = FloatingSidebarGeometry.isOffLeftEdge(point, in: bounds, sidebarWidth: sidebarWidth, side: side)
        let armed = since != nil || fromWindow
        fromWindow = bounds.contains(point) || FloatingSidebarGeometry.shouldReveal(at: point, in: bounds, side: side)
        guard off, armed else { since = nil; return .away }
        if since == nil || point != last { moved = now }
        let start = since ?? now
        since = start
        last = point
        let rested = now - moved >= FloatingSidebarGeometry.offEdgeRest
        return rested || now - start >= FloatingSidebarGeometry.offEdgeLongestWait ? .reveal : .waiting
    }

    public mutating func reset() {
        fromWindow = false
        since = nil
    }
}


/// The spring the hidden sidebar comes out on (mass 1), and how far past its resting place it swings.
///
/// Arc 1.172.2, 27 reveals of a 264 pt sidebar at 120 fps (11 Nov 2026, GitHub #350): the right edge
/// reaches its resting 270 after ~115 ms, reads 274 from ~136 to ~154 ms and 271 again by ~200 ms.
/// Fitted with the end of the motion weighted (rms 4.8 pt, the same from four starting points):
/// stiffness 1134, damping 54, initial velocity 9.1, a 1.54 % swing. The spring fitted on 9 Nov (#293:
/// 759, 46.3, 23.3, within 9 pt) swung 2 % and held it 40 ms longer, which on Cra's wider sidebar
/// uncovered the page left of it.
public struct FloatingSidebarSpring: Equatable, Sendable {
    public var stiffness: Double
    public var damping: Double
    public var initialVelocity: Double

    public init(stiffness: Double, damping: Double, initialVelocity: Double) {
        self.stiffness = stiffness
        self.damping = damping
        self.initialVelocity = initialVelocity
    }

    public static let arc = FloatingSidebarSpring(stiffness: 1134, damping: 54, initialVelocity: 9.1)
    /// How far Arc's 264 pt sidebar travels: to a resting right edge at 270.
    public static let arcTravel: Double = 270

    /// How far past rest the spring swings, as a share of the way it travels (0 when it doesn't).
    public var overshoot: Double {
        let a = damping / 2
        let under = stiffness - a * a
        guard under > 0 else { return 0 }
        let w = under.squareRoot()
        // What is left of the way: e^(-at) (cos wt + b sin wt). Its first turning point is the swing.
        let b = (a - initialVelocity) / w
        var angle = atan(-initialVelocity / (a * b + w))
        if angle <= 0 { angle += .pi }
        let left = exp(-a * angle / w) * (cos(angle) + b * sin(angle))
        return max(0, -left)
    }

    /// The reveal's spring for a sidebar that travels `travel` points. Arc's own up to Arc's travel;
    /// further than that the same spring damped a little more, so the swing stays Arc's ~4 pt and
    /// doesn't grow with the sidebar's width (measured for 264 pt only).
    public static func reveal(travel: Double) -> FloatingSidebarSpring {
        let swing = arc.overshoot * arcTravel
        guard travel > arcTravel else { return arc }
        var low = arc.damping, high = 2 * arc.stiffness.squareRoot()
        for _ in 0..<40 {
            let mid = (low + high) / 2
            let spring = FloatingSidebarSpring(stiffness: arc.stiffness, damping: mid, initialVelocity: arc.initialVelocity)
            if spring.overshoot * travel > swing { low = mid } else { high = mid }
        }
        return FloatingSidebarSpring(stiffness: arc.stiffness, damping: (low + high) / 2, initialVelocity: arc.initialVelocity)
    }
}
