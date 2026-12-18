import Foundation

/// What a Little Window's green button (and Window ▸ Zoom) does (#1849).
///
/// Little Arc's green button zooms it to fill the screen and keeps the page in it (Arc 1.177.0, measured 17 Dec 2026).
/// With the Arc window it would open in full screen, it moves the page there instead, as a new tab selected in that
/// window, and that window's full-screen Space comes forward (a reporter's recording of Arc, 18 Dec 2026, twice).
public enum LittleWindowGreenButton {
    /// Whether the green button moves the page into the browser window "Open in <space>" uses, which is in full screen
    /// (`browserWindowInFullScreen`). A Peek's button expands the Peek, and a window without a page zooms.
    public static func movesPage(hasPage: Bool, isPeek: Bool, browserWindowInFullScreen: Bool) -> Bool {
        hasPage && !isPeek && browserWindowInFullScreen
    }
}
