import Foundation

/// One window's way into full screen when Cra asks for it: a new window from one in full screen (#528), or one that
/// was in full screen when Cra quit (#426). A window is asked more than once on its way in: ⌘N asks with the command
/// bar to open once it's there, and the window asks again as it shows. AppKit's style says full screen only part of the
/// way through the move to its Space, and on macOS 27 later than on 26, so the second ask toggled full screen again
/// mid-move: the window stayed window-sized in a black full-screen Space, with no window buttons, and the command bar
/// never came (GitHub #1289). An ask while an entry is under way is left alone, and what it wanted done once there
/// joins what the first one wanted.
public struct FullScreenEntry {
    /// When Cra toggled full screen, while AppKit hasn't said yet that the window got there or failed to.
    public private(set) var since: Date?
    /// AppKit answers within a second or two; an entry it never answers stops holding later asks after this.
    public static let answerWithin: TimeInterval = 5

    public var entering: Bool { since != nil }

    public init() {}

    public enum Answer: Equatable, Sendable {
        /// Toggle full screen now.
        case toggle
        /// An entry is under way: wait for it.
        case wait
        /// Nothing to do (already there, not visible, or not meant to be in full screen): go on at once.
        case skip
    }

    /// An ask to bring the window into full screen. `inFullScreen` is AppKit's style mask.
    public mutating func ask(visible: Bool, wantsFullScreen: Bool, inFullScreen: Bool, now: Date = Date()) -> Answer {
        if let since, now.timeIntervalSince(since) < Self.answerWithin { return .wait }
        since = nil
        guard visible, wantsFullScreen, !inFullScreen else { return .skip }
        since = now
        return .toggle
    }

    /// AppKit said the window got to full screen, or failed to.
    public mutating func ended() { since = nil }
}
