import Foundation

/// When a page left behind may go into its automatic Picture in Picture. Arc opens it when you switch to another tab,
/// and not when you switch to another space (#703): the page stays in its space, still playing, as it does when you
/// go to another app.
public enum AutoPictureInPictureMoment {
    /// `from`: the space whose pages were on screen; `to`: the space on screen now. Without a space before (the
    /// window's first pages), it's an ordinary switch.
    /// `alsoOnSpaceSwitch`: Settings ▸ Advanced's "Also when you switch spaces" (#1044, not in Arc, off by default): a
    /// space switch opens it too, for a video that should follow you while you work in another space.
    public static func opensOnLeaving(from: UUID?, to: UUID?, alsoOnSpaceSwitch: Bool = false) -> Bool {
        guard let from, let to else { return true }
        return from == to || alsoOnSpaceSwitch
    }

    /// Chrome opens a call's automatic Picture in Picture window (Google Meet's, #198) only while no Picture in Picture
    /// window is up. A call left as a tab whose video is in that window comes back on screen (the video goes home as
    /// its tab is shown) waits until the video's window has closed, then is asked. Asked at once, Chrome refused it, the
    /// video went home, and there was no window at all: Meet in Work, switching back to Personal, where a video had gone
    /// into Picture in Picture when Personal was left (#1044).
    /// `isCall`: the tab left uses the camera or microphone, in a Chromium page. `videoComesHome`: a tab coming on
    /// screen is in Picture in Picture.
    public static func callWaitsForWindow(isCall: Bool, videoComesHome: Bool) -> Bool {
        isCall && videoComesHome
    }

    /// How long Chromium may say a page is in Picture in Picture before its window is up: it shows the window just
    /// after it says so.
    public static let windowGrace: TimeInterval = 2

    /// Chromium can go on saying a page is in Picture in Picture after its window has gone: Hotstar autoplayed the next
    /// episode, the window closed and no leave came, so leaving the tab never asked for the window again (#2210). A page
    /// that has said so for `windowGrace` while no Picture in Picture window is up has lost its window.
    /// `since`: when Cra heard the page enter, nil while it isn't in Picture in Picture.
    public static func lostWindow(inPictureInPictureSince since: Date?, now: Date, windowUp: Bool) -> Bool {
        guard let since, !windowUp else { return false }
        return now.timeIntervalSince(since) >= windowGrace
    }
}

/// Whether a regular tab the agent is working in should appear focused to the page.
@MainActor
public final class MCPPageFocus {
    /// Only the current request may restore focus or start a fallback after Chromium replies.
    public var latestCallRequest: UUID?
    public var attached = false
    public var callLeftForPictureInPicture = false

    public init() {}

    /// A call uses its real visibility while away so it can open and keep its automatic PiP window.
    public var emulated: Bool { attached && !callLeftForPictureInPicture }
}
