import Foundation

/// What closing a browser window in macOS full screen does first (GitHub #1238). On macOS 27 a window closed on its
/// full-screen Space (the close button in the title bar macOS slides down, ⇧⌘W) left that Space behind: black,
/// empty, named "Fullscreen" in Mission Control, one more for every window closed so. There it leaves full screen
/// first, the way the green button takes it out, which takes its Space with it, and closes once it is out, as a
/// window put away into the menu bar already did (#231). On macOS 26 AppKit's own close takes the Space away, so
/// the window closes at once as before.
public enum FullScreenWindowClose: Equatable, Sendable {
    /// Close now.
    case close
    /// Leave full screen, and close once out (or once the wait ends).
    case leaveFullScreenFirst
    /// Already leaving full screen to close: the close comes then.
    case waitForExit

    /// The first macOS that left a closed full-screen window's Space behind.
    public static let firstLeavingSpaceBehind = 27

    public init(fullScreen: Bool, leavingToClose: Bool, macOSMajor: Int, alwaysLeaveFirst: Bool = false) {
        if leavingToClose {
            self = .waitForExit
        } else if fullScreen, alwaysLeaveFirst || macOSMajor >= Self.firstLeavingSpaceBehind {
            self = .leaveFullScreenFirst
        } else {
            self = .close
        }
    }

    /// The longest a window waits to be out of full screen before it closes anyway (AppKit's way out takes under a
    /// second), so a way out that never ends can't keep a window open that was asked to close.
    public static let longestWait: TimeInterval = 3
}
