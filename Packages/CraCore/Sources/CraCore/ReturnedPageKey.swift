import Foundation

/// A key press that a page in Safari's engine heard and left alone. WebKit hands the same press back to the page's view
/// and would pass it on up to the window, where nothing takes a plain key and macOS plays its alert sound: Netflix
/// pauses on Space without cancelling it, and every pause came with the sound (#2809). A Chromium page's press goes to
/// Cra's own shortcuts and the menu bar, then ends without a sound, and so does this one.
public enum ReturnedPageKey {
    public enum Next: Equatable, Sendable {
        /// Cra's shortcuts have it (Esc leaves the window's full screen or closes a Peek there), and it ends here if
        /// none does.
        case cra
        /// On up the views to the window, as without Cra.
        case window
    }

    /// `pageFullscreen`: the page is in WebKit's own full-screen window, which leaves full screen on the Esc that
    /// reaches it. Cra never takes that one: in a Peek it would close the Peek with the video still full screen.
    public static func next(keyCode: UInt16, pageFullscreen: Bool) -> Next {
        pageFullscreen && keyCode == 53 ? .window : .cra
    }
}
