import Foundation

/// What Cra does when it is opened again while it runs: a click on its Dock icon, or a launcher (Raycast, Spotlight,
/// `open -a Cra`) starting it, both of which send the reopen event after bringing Cra forward. Coming forward, macOS
/// usually has the window used last in front already, a Little Window too, and Cra leaves the order alone: it raised the
/// browser window over a Little Window every time, and getting back to it took a window switch. But a launcher's hotkey
/// can bring Cra forward with no window of its own in front (#1789: Cra's menu bar showed, its window stayed behind the
/// other app's), so the window with the keyboard is still ordered front, or, when none has it, the front one of Cra's
/// windows on screen. With nothing of Cra's on screen, the window minimized last comes back, as in every Mac app. Cra
/// brings it back itself: AppKit restores a minimized window only when nothing else of the app is ordered in, and
/// Chrome's windows that hold pages always are, unseen (#2069). Otherwise the browser window comes back: macOS has
/// nothing to bring back when the last browser window was closed (Cra only hides it) or put away in the menu bar.
public enum ReopenWindow: Equatable {
    /// The browser window, Little Window or Settings window with the keyboard comes in front, its Space shown. It was
    /// the one in front already when macOS brought Cra forward, so nothing goes over a Little Window.
    case keyWindow
    /// None of Cra's windows has the keyboard: the front one of them on screen comes in front and takes it.
    case frontWindow
    /// The browser window, Little Window or Settings window minimized last comes back out of the Dock.
    case minimizedWindow
    /// The browser window in use, shown (brought back if it was closed or put away).
    case browserWindow

    /// `craWindowOnScreen`: a browser window, Little Window or Settings window counts as on screen (countsOnScreen).
    /// Panels (command bars, menus, a Peek) and Picture in Picture don't count: nothing to come back to.
    /// `craWindowHasKeyboard`: one of those windows is the key window.
    /// `craWindowMinimized`: one of those windows is minimized.
    public static func on(craWindowOnScreen: Bool, craWindowHasKeyboard: Bool, craWindowMinimized: Bool = false) -> ReopenWindow {
        guard craWindowOnScreen else { return craWindowMinimized ? .minimizedWindow : .browserWindow }
        return craWindowHasKeyboard ? .keyWindow : .frontWindow
    }

    /// Whether one of Cra's windows is on screen for the reopen: shown, not minimized and not faded out. Chrome's window
    /// that holds a profile's pages is ordered in at alpha 0, never seen, and doesn't count.
    public static func countsOnScreen(visible: Bool, minimized: Bool, alpha: Double) -> Bool {
        visible && !minimized && alpha > 0
    }
}
