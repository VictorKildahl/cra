import Foundation

/// What Picture in Picture does when AppKit throws while Cra lays its overlay over Chromium's PiP window.
///
/// The overlay goes on as a child window. AppKit then orders the window's whole group, and every view in it hears
/// that its window is about to show. On a macOS 27.0 beta a remote view (ViewBridge's NSRemoteView) threw there, the
/// exception left `addChildWindow(_:ordered:)` and Cra quit (crash-pip-attach-exception). Caught, the overlay is the
/// window's child but not on screen, and attaching it again shows it. Chromium's window takes no pointer while Cra's
/// overlay is over it, so a PiP window without the overlay can't be moved, played or closed: if AppKit keeps
/// throwing, Chromium gets its window back with its own controls.
public enum PictureInPictureAttach: Equatable {
    /// Attach the overlay again after this many seconds.
    case retry(after: TimeInterval)
    /// Take the overlay off and let Chromium's window take the pointer again.
    case giveBack

    /// Attempts before Chromium gets its window back: about three seconds in all.
    public static let attempts = 8

    /// What follows the `failures`-th throw in a row (1 for the first).
    public static func afterFailure(_ failures: Int) -> PictureInPictureAttach {
        failures < attempts ? .retry(after: 0.1 * Double(max(failures, 1))) : .giveBack
    }
}
