import Foundation

/// A tab's audible state as Chrome keeps it: on as sound starts, off only after `quiet`
/// seconds without sound, so a track change or a pause in someone's talking doesn't blink the
/// tab's speaker or the sidebar's now-playing card. WebKitBrowser feeds it WebKit's "playing
/// audio" and tells its delegate what each step says; BrowserManager feeds it the audible state
/// of a page of Chrome's framework, which comes as it is.
public struct AudibleHold: Equatable, Sendable {
    /// Chrome's tab speaker stays this long after a tab's sound stops (its RecentlyAudibleHelper).
    public static let quiet: TimeInterval = 2

    /// What the tab does after a change of the page's sound.
    public enum Step: Equatable, Sendable {
        /// Tell the delegate the tab is audible.
        case announce
        /// Call `quietEnded()` after `quiet` seconds, unless sound comes back first.
        case holdThenQuiet
        case nothing
    }

    public private(set) var playing = false
    public private(set) var audible = false

    public init() {}

    /// Quiet, and waiting out its `quiet` seconds before the tab goes quiet too. A page moved to
    /// another window in a hold takes it along: the window it arrives in runs the rest of the wait.
    public var holding: Bool { audible && !playing }

    /// What is left of the hold `elapsed` seconds after the page went quiet, never less than none:
    /// a page shown in another window 1 s into its 2 s goes quiet 1 s after it arrives, not 2.
    public static func quietLeft(after elapsed: TimeInterval) -> TimeInterval {
        min(quiet, max(0, quiet - elapsed))
    }

    /// The page's sound started or stopped. Sound coming back within the hold is announced
    /// again though the tab never went quiet: a pause from the sidebar's card has the card show
    /// paused already, and it learns of the page playing again only this way.
    public mutating func setPlaying(_ now: Bool) -> Step {
        let was = playing
        playing = now
        if now {
            guard !audible || !was else { return .nothing }
            audible = true
            return .announce
        }
        return audible ? .holdThenQuiet : .nothing
    }

    /// The hold ran out. True: tell the delegate the tab went quiet.
    public mutating func quietEnded() -> Bool {
        guard !playing, audible else { return false }
        audible = false
        return true
    }
}
