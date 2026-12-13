import Foundation

/// What Cra does when it is opened again while it runs: a click on its Dock icon, or a launcher (Raycast, Spotlight,
/// `open -a Cra`) starting it, both of which send the reopen event after bringing Cra forward. Coming forward, macOS has
/// already put the window used last in front, a Little Window too. Cra raised the browser window over it every time,
/// and getting back to the Little Window took a window switch. Now Cra leaves the windows as macOS put them, and shows
/// the browser window only when nothing of Cra's is on screen: macOS has nothing to bring back when the last browser
/// window was closed (Cra only hides it) or put away in the menu bar, or when every window is minimized.
public enum ReopenWindow: Equatable {
    /// The windows stay as macOS put them as Cra came forward.
    case leaveAsIs
    /// The browser window in use, shown (brought back if it was closed or put away).
    case browserWindow

    /// `craWindowOnScreen`: a browser window, Little Window or Settings window is visible, not minimized and not
    /// faded out. Panels (command bars, menus, a Peek) and Picture in Picture don't count: nothing to come back to.
    public static func on(craWindowOnScreen: Bool) -> ReopenWindow {
        craWindowOnScreen ? .leaveAsIs : .browserWindow
    }
}
