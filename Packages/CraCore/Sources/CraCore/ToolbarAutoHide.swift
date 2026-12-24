import CoreGraphics
import Foundation

/// Settings ▸ Tabs ▸ "Hide the toolbar until the pointer reaches the top of the page" (not in Arc;
/// Zen's compact mode for its toolbar). The toolbar stops taking room above the page: it floats
/// over the page's top edge, out of sight until the pointer comes to the top of the card, and goes
/// again once the pointer has left it.
///
/// Points are in AppKit's coordinates (y grows upward), so a card's top edge is its `maxY`.
public enum ToolbarAutoHide {
    /// How far into the page's top the strip that brings the toolbar out reaches. The margin above
    /// the card counts as well, so only an edge-to-edge page has to be hit this precisely. "Show the
    /// toolbar without waiting" keeps this same edge and skips only the pause.
    public static let revealInside: CGFloat = 6
    /// How far above the window the strip reaches, for a pointer thrown past the top edge.
    public static let revealOutside: CGFloat = 4
    /// How far above the window a toolbar that is out stays out: the pointer may overshoot the top
    /// edge and come back to the bar. DiaTweaks' "Show Toolbar on Hover" keeps its bar for 24 pt
    /// past the window's top edge (Hover.m, `pointerAbovePage`), and that is what this copies. The
    /// strip that brings a hidden bar out keeps its 4 pt, so brushing the edge still reveals nothing
    /// by accident.
    public static let leaveOutside: CGFloat = 24
    /// How far under the toolbar the pointer may drift before the toolbar is let go.
    public static let leaveSlack: CGFloat = 16
    /// How long the pointer rests in the strip before the toolbar comes out: a pointer on its way
    /// to the top of a page, or passing over the edge, brings nothing out.
    public static let revealDwell: TimeInterval = 0.1
    /// The pointer waits this long in the strip before the toolbar comes out. The sidebar's
    /// "Show the hidden sidebar without waiting" has a twin for the toolbar (#1229's pattern).
    public static func revealWait(atOnce: Bool) -> TimeInterval { atOnce ? 0 : revealDwell }
    /// How long after the pointer left before the toolbar goes, so a hand that slips off the bar
    /// and comes back keeps it.
    public static let hideDelay: TimeInterval = 0.35
    /// With "show the toolbar without waiting" the bar goes the moment the pointer leaves its keep
    /// zone: no grace period, but the 80 ms slide still plays on the way out.
    public static func hideDelay(atOnce: Bool) -> TimeInterval { atOnce ? 0 : hideDelay }
    public static let revealDuration: TimeInterval = 0.16
    public static let hideDuration: TimeInterval = 0.12
    /// With "show the toolbar without waiting" the slide still happens, just quickly, in both directions.
    public static func revealDuration(atOnce: Bool) -> TimeInterval { atOnce ? 0.06 : revealDuration }
    public static func hideDuration(atOnce: Bool) -> TimeInterval { atOnce ? 0.08 : hideDuration }

    /// Whether the toolbar floats over the page instead of sitting above it. Only the toolbar of a
    /// page shown alone does: a split's panes keep their bars, since those say which pane is which,
    /// and so does the developer bar, which is there to be seen. With DevTools open the page is in
    /// a window of its own that nothing of Cra's can float over, so the toolbar sits above it again.
    public static func floats(enabled: Bool, toolbarShown: Bool, panes: Int, developerBar: Bool, devToolsOpen: Bool,
                              pageFullscreen: Bool) -> Bool {
        enabled && toolbarShown && panes == 1 && !developerBar && !devToolsOpen && !pageFullscreen
    }

    /// Whether a Little Window's toolbar floats over its page (`autoHideLittleWindowToolbar`, GitHub #435).
    /// Only over a page in the window's own view: ⌥⌘N's card is all bar, a Peek has its own, a page in
    /// full screen shows nothing of Cra's, and DevTools or a page that came as a window of its own
    /// (Chrome-style hosting) sit above anything the window draws.
    public static func littleWindowFloats(enabled: Bool, card: Bool, peek: Bool, pageFullscreen: Bool, devToolsOpen: Bool,
                                          pageInOwnWindow: Bool) -> Bool {
        enabled && !card && !peek && !pageFullscreen && !devToolsOpen && !pageInOwnWindow
    }

    /// Whether a Peek's bar floats over its page (`autoHidePeekToolbar`, GitHub #493): the Peek's own
    /// switch, by the Little Window's rules. An easel's Peek has no bar to float, a page in full screen
    /// shows nothing of Cra's, and DevTools or a page in a window of its own sit above the card.
    public static func peekFloats(enabled: Bool, hasBar: Bool, pageFullscreen: Bool, devToolsOpen: Bool,
                                  pageInOwnWindow: Bool) -> Bool {
        enabled && hasBar && !pageFullscreen && !devToolsOpen && !pageInOwnWindow
    }

    /// Whether a Little Window or a Peek shows its bar at all, floating or above the page. `barless`:
    /// ⌥⌘N's card or an easel's Peek, which have none. A page in full screen (a video) has the whole
    /// window, as the browser window's does: the page is a view under the bar, so the bar has to go.
    public static func littleWindowHasBar(barless: Bool, pageFullscreen: Bool) -> Bool {
        !barless && !pageFullscreen
    }

    /// The strip that brings the toolbar out: the top of the card and everything above it, up to
    /// just outside the window (`container` is the view the card sits in).
    public static func inRevealStrip(_ point: CGPoint, card: CGRect, container: CGRect) -> Bool {
        point.x >= card.minX && point.x <= card.maxX
            && point.y >= card.maxY - revealInside && point.y <= container.maxY + revealOutside
    }

    /// Where the pointer keeps a toolbar that is out: on the bar, a little under it, and above it.
    public static func inKeepZone(_ point: CGPoint, card: CGRect, container: CGRect, barHeight: CGFloat) -> Bool {
        point.x >= card.minX && point.x <= card.maxX
            && point.y >= card.maxY - barHeight - leaveSlack && point.y <= container.maxY + leaveOutside
    }

    /// How far from the bar's bottom edge the top of something that hangs from it may be: Cra's
    /// popovers overlap the bar by 4 pt, and a popup's shadow or arrow shifts its frame a little.
    public static let hangTolerance: CGFloat = 14

    /// Whether a window of Cra's (its frame, on screen) hangs from the bar of that card: its top
    /// edge is at the bar's bottom and it is narrower than the card. The page's own window and the
    /// overlay panel cover the card and start elsewhere, so they don't count.
    public static func hangsFromBar(_ frame: CGRect, card: CGRect, barHeight: CGFloat) -> Bool {
        let barBottom = card.maxY - barHeight
        return abs(frame.maxY - barBottom) <= hangTolerance && frame.width < card.width - 40
            && frame.maxX > card.minX && frame.minX < card.maxX
    }

    /// Where a pointer sample is, for the tracker.
    public enum Pointer: Equatable, Sendable {
        /// In the strip at the top of the card.
        case strip
        /// On the toolbar or close enough to keep it.
        case bar
        /// Over the page, or anywhere else in the window that isn't the toolbar's.
        case away
        /// Over something that hangs from the window (a popover, a menu): no telling, so nothing changes.
        case elsewhere
    }

    /// Whether a pointer monitor event is continuous motion or a discrete state transition.
    public enum PointerEvent: Equatable, Sendable {
        case move
        case transition
    }

    /// `followers` are what moved under the bar with it and goes back when it goes (the find bar,
    /// `FindBarPlacement`): the pointer on one keeps a bar that is out, so nothing slides away
    /// from under the pointer.
    public static func classify(_ point: CGPoint, card: CGRect, container: CGRect, barHeight: CGFloat, shown: Bool,
                                followers: [CGRect] = []) -> Pointer {
        if inRevealStrip(point, card: card, container: container) { return .strip }
        if shown, inKeepZone(point, card: card, container: container, barHeight: barHeight) { return .bar }
        if shown, followers.contains(where: { $0.contains(point) }) { return .bar }
        return .away
    }
}

/// Whether the floating toolbar is out, from pointer samples, keyboard focus and the clock.
///
/// The pointer has to rest in the strip for `revealWait` before the toolbar comes out, and has to
/// be away for `hideDelay` (0 with "show the toolbar without waiting") before it goes. A resting
/// pointer sends no samples, so each sample
/// returns when to look again; `tick(at:)` is that look. Keyboard focus on one of the bar's
/// buttons brings it out too, and keeps it out until the focus leaves (`focus(_:at:)`).
public struct ToolbarAutoHideTracker: Equatable, Sendable {
    public private(set) var shown = false
    /// How long the pointer rests in the strip before the bar comes out (`ToolbarAutoHide.revealWait`).
    public var revealWait: TimeInterval = ToolbarAutoHide.revealDwell
    /// How long the pointer stays away before the bar goes (`ToolbarAutoHide.hideDelay`, or 0 with
    /// "show the toolbar without waiting").
    public var hideDelay: TimeInterval = ToolbarAutoHide.hideDelay
    /// One of the bar's buttons has the keyboard focus.
    public private(set) var focused = false
    /// Minimum gap between continuous pointer-move samples while the bar is out (20 Hz, matching the fast timer).
    public static let moveSampleInterval: TimeInterval = 1.0 / 20

    private var last: ToolbarAutoHide.Pointer = .away
    private var held = false
    private var stripSince: TimeInterval?
    private var awaySince: TimeInterval?
    private var lastSampleAt: TimeInterval?

    public init() {}

    /// The browser window gets moves as events, but a window can move under a still pointer.
    /// Keep the fast beat for the strip's wait and for dismissal, even as another window takes over. A bar held out by a
    /// button or a popover is one to dismiss: nothing says when that ends. With the pointer or the focus on it the bar
    /// stays, and the slow beat is enough.
    public func pollInterval(receivesPointer: Bool) -> TimeInterval? {
        guard receivesPointer || (shown && !focused) else { return nil }
        let waits = shown ? !focused && (last == .away || held || !receivesPointer) : stripSince != nil
        return waits ? 1.0 / 20 : 1.0 / 4
    }

    /// Delay before sampling a pointer event at `now`, or `nil` to sample at once.
    /// Hidden bars and discrete transitions always sample immediately; shown bars cap continuous moves to `moveSampleInterval`.
    public func sampleDelay(for event: ToolbarAutoHide.PointerEvent, at now: TimeInterval) -> TimeInterval? {
        guard event == .move, shown, let lastSampleAt else { return nil }
        let elapsed = now - lastSampleAt
        guard elapsed >= 0, elapsed < Self.moveSampleInterval else { return nil }
        return Self.moveSampleInterval - elapsed
    }

    /// One pointer sample. `held` keeps a toolbar that is out where it is: a mouse button is down
    /// (a drag that began on the bar, a menu being pulled), or something hangs under the bar.
    /// Returns the time to call `tick(at:)`, when the state may change without the pointer moving.
    @discardableResult
    public mutating func sample(_ pointer: ToolbarAutoHide.Pointer, held: Bool = false, at now: TimeInterval) -> TimeInterval? {
        last = pointer
        self.held = held
        let due = step(at: now)
        lastSampleAt = shown ? now : nil
        return due
    }

    /// The same sample again, later.
    @discardableResult
    public mutating func tick(held: Bool? = nil, at now: TimeInterval) -> TimeInterval? {
        if let held { self.held = held }
        let due = step(at: now)
        if !shown { lastSampleAt = nil }
        return due
    }

    /// A sample as if the pointer just got there: a wait in the strip starts at `now`, not when the
    /// pointer first entered. Scenarios use it to ask what one fresh sample at a point does.
    @discardableResult
    public mutating func arrive(_ pointer: ToolbarAutoHide.Pointer, held: Bool = false, at now: TimeInterval) -> TimeInterval? {
        last = pointer
        self.held = held
        stripSince = nil
        awaySince = nil
        let due = step(at: now)
        lastSampleAt = shown ? now : nil
        return due
    }

    /// The keyboard focus came to one of the bar's buttons (Tab with Full Keyboard Access on, Shift-Tab
    /// back into it) or left the bar. Focus brings the bar out at once: there is no pointer passing
    /// by to wait out, and the button with the focus ring has to be seen. The bar stays out while it
    /// has the focus, wherever the pointer is, and once the focus has left it goes the usual way.
    /// Returns the time to call `tick(at:)`, as `sample` does.
    @discardableResult
    public mutating func focus(_ inBar: Bool, at now: TimeInterval) -> TimeInterval? {
        guard inBar != focused else { return nil }
        focused = inBar
        guard inBar else {
            let due = step(at: now)
            if !shown { lastSampleAt = nil }
            return due
        }
        shown = true
        stripSince = nil
        awaySince = nil
        lastSampleAt = nil
        return nil
    }

    /// Out now, whatever the pointer does: something asked for the toolbar (a popover hangs under
    /// one of its buttons). It goes again the usual way once the pointer is away and nothing holds it.
    public mutating func bringOut() {
        shown = true
        stripSince = nil
        awaySince = nil
        lastSampleAt = nil
    }

    /// Hidden now: the toolbar stopped floating, or another tab took the card. The focus is forgotten
    /// too; whoever still sees it on the bar says so again.
    public mutating func reset() {
        // Both waits are the setting's, not the pointer's: they stay for when the bar floats again.
        let wait = revealWait
        let delay = hideDelay
        self = ToolbarAutoHideTracker()
        revealWait = wait
        hideDelay = delay
    }

    private mutating func step(at now: TimeInterval) -> TimeInterval? {
        if shown {
            stripSince = nil
            guard last == .away, !held, !focused else { awaySince = nil; return nil }
            let start = awaySince ?? now
            awaySince = start
            // Compared with the time handed back, so the look asked for is never a hair too early.
            let due = start + hideDelay
            guard now >= due else { return due }
            shown = false
            awaySince = nil
            return nil
        }
        awaySince = nil
        guard last == .strip else { stripSince = nil; return nil }
        let start = stripSince ?? now
        stripSince = start
        let due = start + revealWait
        guard now >= due else { return due }
        shown = true
        stripSince = nil
        return nil
    }
}

extension AppSettings {
    /// Whether a page shown alone has its toolbar floating over it (`autoHideToolbar`). The
    /// developer bar on a Developer Mode site stays where it is; the shell adds the rules that
    /// need the window (a split, DevTools, a page in full screen).
    public func hidesToolbar(above url: String?) -> Bool {
        autoHideToolbar && showToolbar && url.map(isDeveloperMode) != true
    }

    /// Whether a tab's page going from `old` to `new` changes the bar the window lays out above it: the developer bar
    /// shows or goes with the toolbar hidden, or the toolbar stops or starts floating (#2142). Both turn on Developer
    /// Mode for the site, so a move within one site, or between two sites alike, changes nothing.
    public func changesWindowBar(from old: String?, to new: String?) -> Bool {
        showsBar(above: old) != showsBar(above: new) || hidesToolbar(above: old) != hidesToolbar(above: new)
    }
}
