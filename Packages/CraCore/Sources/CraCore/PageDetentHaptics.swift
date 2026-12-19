import CoreGraphics
import Foundation

/// When a sidebar swipe between pages (the spaces, and the Library before the first one) asks
/// the trackpad for a tick.
///
/// While the fingers move it ticks each time the page nearest the strip changes, as Arc 1.171's
/// `PageSwipeController` does (`performsPageDetentHaptics`, `lastDetentPageID`: the position
/// rounded half away from zero, checked only in its tracking loop, never in the settle or for a
/// wheel). That alone leaves a flick silent: it changes the page from a quarter of the way
/// across, so no detent is crossed (issue #260). So the release also ticks when the page the
/// swipe lands on is not the one that last ticked. Every page change then ends on exactly one
/// tick for the page it lands on, and a swipe that settles back where its last tick was says
/// nothing more.
///
/// A Force Touch trackpad only taps while a finger is on it, so that tick at the lift is lost on a
/// quick flick (issue #1392). A swipe between spaces (`trackSpaceSwipe(position:pages:)`) ticks
/// instead as it sets off toward the next page, while the fingers are surely down; the drag past
/// half and the lift then add nothing for that page.
///
/// Pages are counted from where the swipe began (0), + toward the next space. The Library before the
/// first space counts as that space's page (LibrarySwipe.detentPage): Arc's swipe into it and out
/// gives no tick (#942).
public struct PageDetentHaptics: Sendable, Equatable {
    /// The page the last tick was for, or the swipe's starting page before any tick.
    public private(set) var page: Int
    /// The page the swipe began on.
    public let start: Int
    /// Whether the swipe has set off from `start` yet.
    private var setOff = false
    /// Whether `page` was ticked as the swipe set off toward it, the strip still short of halfway there.
    private var leaning = false

    /// Pages the strip must be out from where the swipe began for it to count as setting off (#1392).
    public static let setOffDistance: CGFloat = 0.01

    public init(page: Int = 0) {
        self.page = page
        self.start = page
    }

    /// The strip at `position` pages while the fingers move, `pages` being the ones it can land
    /// on (the rubber band past either end is not a page). Returns whether to tick.
    public mutating func track(position: CGFloat, pages: ClosedRange<Int>) -> Bool {
        guard position.isFinite else { return false }
        let nearest = Int(position.rounded(.toNearestOrAwayFromZero))
        guard pages.contains(nearest), nearest != page else { return false }
        page = nearest
        return true
    }

    /// The strip at `position` pages while the fingers swipe between spaces, `pages` being the ones it can land on.
    /// A quick flick is two to four trackpad events long and the fingers lift on the last one, so a tick there or at
    /// the lift is lost (#1392). So the swipe ticks once as it sets off toward a page that is there, while the fingers
    /// are surely down, flick or slow drag. That tick holds until the strip is past half (no second tick there); short
    /// of half, a swipe turned around past where it began ticks for the page on the other side. Past half, Arc's
    /// detent (`track(position:pages:)`): back past half ticks for home. Returns whether to tick.
    public mutating func trackSpaceSwipe(position: CGFloat, pages: ClosedRange<Int>) -> Bool {
        guard position.isFinite else { return false }
        let offset = position - CGFloat(start)
        let toward: Int? = offset > Self.setOffDistance ? start + 1 : offset < -Self.setOffDistance ? start - 1 : nil
        if !setOff, let toward {
            setOff = true
            if pages.contains(toward) {
                leaning = true
                page = toward
                return true
            }
        }
        if leaning {
            if Int(position.rounded(.toNearestOrAwayFromZero)) == start {
                guard let toward, toward != page, pages.contains(toward) else { return false }
                page = toward
                return true
            }
            leaning = false
        }
        return track(position: position, pages: pages)
    }

    /// The fingers lifted and the strip settles on page `target`. Returns whether to tick.
    public mutating func land(on target: Int) -> Bool {
        guard target != page else { return false }
        page = target
        return true
    }
}

/// Where a sideways swipe between spaces lands if the fingers lift now: a flick, faster than `flickSpeed` pages a
/// second, goes one page its way; slower, a strip more than half a page out goes on; a page that isn't there
/// (`pages`, counted from the space the swipe began on) keeps the space.
public enum SpaceSwipeLanding {
    public static let flickSpeed: CGFloat = 0.8

    /// How far the strip goes for the fingers' travel (GitHub #1700): half a point a point of scroll, as Arc's space
    /// swipe goes (0.49 measured, Arc 1.171) and its Library does (travel / 836 for a 417 pt Library). Cra went 1:1,
    /// Dia's structure taken as its pace, so a quick flick's accelerated deltas carried the strip a whole page before
    /// the fingers lifted and the slide was gone; at Arc's pace the flick takes it part of the way and the settle
    /// slides it the rest.
    public static let tracking: CGFloat = 0.5

    /// The strip's position, in pages from the space the swipe began on, for `travel` points of scroll (natural
    /// scrolling: fingers left, negative travel, go to the next space).
    public static func pages(travel: CGFloat, width: CGFloat) -> CGFloat {
        -travel * tracking / max(1, width)
    }

    /// The strip's speed in pages a second for `moved` points of scroll over `span` seconds, as `pages(travel:)`
    /// counts them; a lone sample carries no timing, so it is a slow lift.
    public static func velocity(moved: CGFloat, span: TimeInterval, width: CGFloat) -> CGFloat {
        span > 0.004 ? pages(travel: moved, width: width) / CGFloat(span) : 0
    }

    public static func step(position: CGFloat, velocity: CGFloat, pages: ClosedRange<Int>) -> Int {
        var step = 0
        if abs(velocity) > flickSpeed { step = velocity > 0 ? 1 : -1 } else if abs(position) > 0.5 { step = position > 0 ? 1 : -1 }
        return pages.contains(step) ? step : 0
    }
}

/// Which sidebar-swipe gesture is asking the trackpad for a tick (#1392, #2052).
///
/// Settings' "Haptic feedback when switching spaces" (`AppSettings.hapticFeedbackOnSpaceSwipe`) silences the ticks
/// for switching between existing spaces (`.spaceSwitch`), while keeping the confirmation tap when the new-space `+`
/// ring past the last space fills or empties (`.newSpaceRing`, #2052; Arc taps on both in `docs/arc-parity.md`, and
/// the #2052 report notes Arc 1.177 switches spaces without a tap).
public enum SidebarSwipeHaptic: Sendable {
    /// A detent or landing tick while paging between spaces.
    case spaceSwitch
    /// The confirmation tap when the new-space `+` ring past the last space fills or empties.
    case newSpaceRing

    /// Whether this tick plays when Settings' "Haptic feedback when switching spaces" is `spaceSwitchHaptics`.
    public func shouldPerform(spaceSwitchHaptics: Bool) -> Bool {
        switch self {
        case .spaceSwitch: spaceSwitchHaptics
        case .newSpaceRing: true
        }
    }
}
