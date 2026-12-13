import Foundation

/// Which window comes forward when Cra is opened again while it runs: a click on its Dock icon, or a launcher
/// (Raycast, Spotlight, `open -a Cra`) starting it, both of which send the reopen event. Cra raised the browser
/// window every time, so a Little Window the user was in went behind it and took a window switch to get back to.
/// Like any Mac app, Cra now brings back the window used last while it is on screen, and shows the browser window
/// only when there is none (all closed, put away in the menu bar, or minimized).
public enum ReopenWindow: Equatable {
    /// The window used last, left as the one in front.
    case lastUsed
    /// The browser window in use, shown (brought back if it was closed or put away).
    case browserWindow

    /// `lastUsedOnScreen`: the browser window, Little Window or Settings window that last had the keyboard is
    /// visible, not minimized and not faded out. Panels (command bars, menus, a Peek) and Picture in Picture never
    /// count as used last.
    public static func on(lastUsedOnScreen: Bool) -> ReopenWindow {
        lastUsedOnScreen ? .lastUsed : .browserWindow
    }
}
