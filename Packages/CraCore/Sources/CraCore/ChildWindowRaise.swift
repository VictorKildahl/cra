/// When a browser window puts its panels (status bubble, find bar, Peeks, the floating sidebar) back on top of its other
/// child windows (GitHub #1774). Ordering a child of a window that is on a macOS Space not in front makes macOS switch to
/// that Space: a tab selected in two full-screen windows went back to the other window in the background (#1499) when
/// the window in use switched away from it, that window put its panels back on top, and macOS took the user there; on
/// several displays a display left on a desktop came back to Cra. Such a window reorders them once it is back in sight.
public enum ChildWindowRaise {
    /// Whether the window reorders its children now. A window not on screen at all (being made, put away) is not on
    /// another Space, and orders as before.
    public static func raisesNow(windowVisible: Bool, onActiveSpace: Bool) -> Bool {
        !windowVisible || onActiveSpace
    }
}
