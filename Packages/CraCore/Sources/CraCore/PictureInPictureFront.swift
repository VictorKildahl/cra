import Foundation

/// Cra in front for its Picture in Picture window (#741).
///
/// macOS gives a trackpad pinch only to the app in front: with another app in front, a pinch over the window went
/// nowhere (a probe app, 24 Nov 2026: no pinch event reached a background app's window, its app-wide monitors or a
/// global monitor; brought forward, every one did). Arc 1.173.1 is the same: a pinch over its window does nothing
/// until a click on the window brings Arc forward (its menu bar shows Arc), and then it resizes. Cra's window is a
/// non-activating panel (#206), so a click left Cra in the background and the pinch still went nowhere. Now a press
/// on the window brings Cra forward, as Arc's does, without its browser windows: they stay behind the app the user
/// was in, and one that AppKit gives the keyboard as Cra comes forward isn't the user in it, so an automatic Picture
/// in Picture's video stays out. That holds until the user uses another of Cra's windows or Cra goes behind again.
///
/// Except with a browser window on another Space (Cra in full screen there, the desktop on screen, #1275): macOS takes
/// an app that comes forward to the Space of its window, whatever window has the keyboard or main by then (probe, 6 Dec
/// 2026: the overlay key and main within a turn of the activation, the switch still came 0.3 s later), so the press
/// took the user back to the video's tab with the video still in Picture in Picture. There the press leaves Cra behind.
public struct PictureInPictureFront: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Bring Cra forward now, for the window.
        case comeForward
        /// Cra is in front already: the press only gives the window the keyboard, for the playback keys (#886).
        case none
        /// Cra stays behind: coming forward would take the user to a browser window's Space (#1275).
        case stayBehind
    }

    /// Cra is in front for the window only: none of its other windows is in use.
    public private(set) var inFrontForWindow = false

    public init() {}

    /// A press on the window (its video or its controls). `browserWindowElsewhere`: one of Cra's browser windows is open
    /// on another Space.
    public mutating func pressed(craActive: Bool, browserWindowElsewhere: Bool = false) -> Step {
        guard !craActive else { return .none }
        guard !browserWindowElsewhere else { return .stayBehind }
        inFrontForWindow = true
        return .comeForward
    }

    /// A click or a key in another of Cra's windows: the user is using Cra.
    public mutating func craUsed() {
        inFrontForWindow = false
    }

    /// Cra went behind another app.
    public mutating func craLeft() {
        inFrontForWindow = false
    }

    /// Cra came forward some other way (⌘⇥, the Dock) with a video in Picture in Picture and a browser window on another
    /// Space (Cra in full screen there): whether Cra brings that window forward, as macOS does for an app with no window
    /// on the Space on screen (#1280). The Picture in Picture window is on every Space, so macOS counted it as Cra's
    /// window there and left the desktop on screen: Cra was the app in front with its browser window out of sight, and
    /// the video stayed out (WebKit's grew to the size of its page on that desktop). Not for a press on the Picture in
    /// Picture window (#1275: the pointer is down as Cra comes forward for it), not while Cra came forward for that
    /// window, and not with another of Cra's windows on screen (a Little Window), where macOS has the right window.
    public func raisesBrowserWindowComingForward(videoOut: Bool, pointerDown: Bool, craWindowOnScreen: Bool,
                                                 browserWindowElsewhere: Bool) -> Bool {
        videoOut && !pointerDown && !inFrontForWindow && !craWindowOnScreen && browserWindowElsewhere
    }

    /// Whether a browser window taking the keyboard means the user is back in it (its tab's automatic Picture in
    /// Picture video comes home then). Not while Cra came forward for the window only.
    public var browserKeyIsUse: Bool { !inFrontForWindow }
}
