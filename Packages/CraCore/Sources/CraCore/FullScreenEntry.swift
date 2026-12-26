import CoreGraphics
import Foundation

/// One window's way into full screen when Cra asks for it: a new window from one in full screen (#528), or one that
/// was in full screen when Cra quit (#426). A window is asked more than once on its way in: ⌘N asks with the command
/// bar to open once it's there, and the window asks again as it shows. AppKit's style says full screen only part of the
/// way through the move to its Space, and on macOS 27 later than on 26, so the second ask toggled full screen again
/// mid-move: the window stayed window-sized in a black full-screen Space, with no window buttons, and the command bar
/// never came (GitHub #1289). An ask while an entry is under way is left alone, and what it wanted done once there
/// joins what the first one wanted.
///
/// 0.1.67 on macOS 27.2.1 still left ⌘N's window windowed in a black "Fullscreen" Space, now with its buttons: Cra asked
/// in the same turn that showed the window, AppKit made the Space and failed the entry 0.07 s in, and the green button
/// then made a second Space (#1289, #1318). The ask now waits until the window is on the active Space, and Cra toggles on a
/// later turn, as Chromium posts its own toggle. An entry AppKit fails anyway is tried once more.
public struct FullScreenEntry {
    /// When Cra toggled full screen, while AppKit hasn't said yet that the window got there or failed to.
    public private(set) var since: Date?
    /// AppKit answers within a second or two; an entry it never answers stops holding later asks after this.
    public static let answerWithin: TimeInterval = 5
    /// A window that never reaches the active Space (it stays on another desktop) goes in from where it is after this.
    public static let spaceWithin: TimeInterval = 1
    /// How often an ask that got `.notYet` comes back.
    public static let askAgainAfter: TimeInterval = 0.05
    /// A failed entry is tried again once the move it started has settled.
    public static let retryAfter: TimeInterval = 0.5
    /// When the window was first asked while not on the active Space.
    private var notOnSpaceSince: Date?
    /// The entry under way is already the second try.
    private var retrying = false
    /// An entry failed behind the lock screen, and the unlock asks again (`unlocked`).
    private var owedToUnlock = false

    public var entering: Bool { since != nil }

    public init() {}

    /// From macOS 27, AppKit grows a windowed snapshot into the new Space and drops typing during
    /// the slide (#1318). Earlier systems can present the new window and deliver its keys unaided.
    public static func needsCustomTransition(macOSMajor: Int) -> Bool {
        let firstScalingNewWindows = 27
        return macOSMajor >= firstScalingNewWindows
    }

    /// Whether a full-screen toggle waits until the window is in: AppKit has announced the entry (`entering`) and the
    /// window's style already says full screen, so AppKit takes the toggle as the way out. ⌘N's window from one in full
    /// screen gets that style from Cra before AppKit has finished, and a way out then raised "Must have content
    /// controller" and stopped Cra, as when ⇧⌘W closed it while it slid in (crash-close-entering-full-screen, 1.0.4).
    public static func holdsToggle(entering: Bool, styleSaysFullScreen: Bool) -> Bool { entering && styleSaysFullScreen }

    public enum Answer: Equatable, Sendable {
        /// Toggle full screen now.
        case toggle
        /// An entry is under way: wait for it.
        case wait
        /// The window isn't on the active Space yet: ask again after `askAgainAfter`.
        case notYet
        /// Nothing to do (already there, not visible, or not meant to be in full screen): go on at once.
        case skip
    }

    /// An ask to bring the window into full screen. `inFullScreen` is AppKit's style mask, `onActiveSpace` the window's
    /// `isOnActiveSpace`.
    public mutating func ask(visible: Bool, wantsFullScreen: Bool, inFullScreen: Bool, onActiveSpace: Bool = true,
                             now: Date = Date()) -> Answer {
        if let since, now.timeIntervalSince(since) < Self.answerWithin { return .wait }
        since = nil
        guard visible, wantsFullScreen, !inFullScreen else { notOnSpaceSince = nil; return .skip }
        if !onActiveSpace {
            let first = notOnSpaceSince ?? now
            notOnSpaceSince = first
            if now.timeIntervalSince(first) < Self.spaceWithin { return .notYet }
        }
        notOnSpaceSince = nil
        since = now
        return .toggle
    }

    /// An ask for a window that isn't on screen yet: a new window from one in full screen (#528). On macOS 27.2.1 the new
    /// window shown windowed got a Space of its own, which its entry into full screen half a second later left behind
    /// ("Fullscreen" in Mission Control), with a two-step animation (GitHub #1318); Safari and Chrome open straight into
    /// full screen. Toggled before it is ordered in, AppKit shows it in its full-screen Space at once. True: toggle now,
    /// then show the window. False: show it and ask as it shows (`ask`).
    public mutating func askBeforeShowing(wantsFullScreen: Bool, inFullScreen: Bool, now: Date = Date()) -> Bool {
        if let since, now.timeIntervalSince(since) < Self.answerWithin { return false }
        guard wantsFullScreen, !inFullScreen else { return false }
        notOnSpaceSince = nil
        since = now
        return true
    }

    /// Whether a window with no tab may hold its hidden sidebar out now (#483). The sidebar's panel is a window of its own:
    /// put on screen while the window is still on its way into full screen, it was one more window for macOS 27 to place
    /// (#1318). It comes out once the window is there, or once the entry failed.
    public var letsSidebarOut: Bool { !entering }

    /// AppKit said the window got to full screen.
    public mutating func ended() {
        since = nil
        retrying = false
        owedToUnlock = false
    }

    public enum Failure: Equatable, Sendable {
        /// Ask again after `retryAfter`; what was to happen once there waits for that try.
        case retry
        /// Go on in the window as it is.
        case giveUp
    }

    /// AppKit said the window failed to get to full screen. Behind a locked screen it fails every time, and the unlock asks
    /// again (`unlocked`).
    public mutating func failed(screenLocked: Bool) -> Failure {
        since = nil
        owedToUnlock = screenLocked
        guard !retrying, !screenLocked else { retrying = false; return .giveUp }
        retrying = true
        return .retry
    }

    /// The screen was unlocked. True, once: an entry failed behind the lock screen, so ask again after `retryAfter`. A Cra
    /// that macOS starts before the unlock, as after a restart, otherwise kept its full-screen window windowed (#2587).
    public mutating func unlocked() -> Bool {
        defer { owedToUnlock = false }
        return owedToUnlock
    }

    /// Whether a window in full screen took its screen, for cra.log's "full screen: in" line (#1318). On a screen with a
    /// camera housing the window ends below it, at the menu bar's height: 33 pt on a 16" MacBook Pro whose safe-area
    /// inset (`topInset`) says 32. A window that fills the rest fills it too.
    public static func fills(window: CGRect, screen: CGRect, topInset: CGFloat) -> Bool {
        let close = { (a: CGFloat, b: CGFloat) in abs(a - b) < 0.5 }
        guard close(window.minX, screen.minX), close(window.width, screen.width), close(window.minY, screen.minY) else { return false }
        let gap = screen.maxY - window.maxY
        return abs(gap) < 0.5 || (topInset > 0 && gap > 0 && gap <= topInset + 1.5)
    }
}
