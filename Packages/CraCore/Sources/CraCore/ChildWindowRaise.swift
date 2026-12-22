/// When a browser window puts its panels (status bubble, find bar, Peeks, the floating sidebar) back on top of its other
/// child windows (GitHub #1774). Ordering a child of a window that is on a macOS Space not in front makes macOS switch to
/// that Space: a tab selected in two full-screen windows went back to the other window in the background (#1499) when
/// the window in use switched away from it, that window put its panels back on top, and macOS took the user there; on
/// several displays a display left on a desktop came back to Cra. Such a window reorders them once it is back in sight.
/// A hover card or tip over such a window doesn't open at all (#1930): the pointer rests on the window in front, and the
/// one on the other desktop, at the same place, takes it for its own control's.
public enum ChildWindowRaise {
    /// Whether the window reorders its children now. A window not on screen at all (being made, put away) is not on
    /// another Space, and orders as before.
    public static func raisesNow(windowVisible: Bool, onActiveSpace: Bool) -> Bool {
        !windowVisible || onActiveSpace
    }

    /// `raisesNow(windowVisible:onActiveSpace:)` for a window that may be held back for a web app's launch (#2072): one
    /// made but not to be shown waits, since ordering a child in orders its parent in first.
    public static func raisesNow(windowVisible: Bool, onActiveSpace: Bool, heldBack: Bool) -> Bool {
        (windowVisible || !heldBack) && raisesNow(windowVisible: windowVisible, onActiveSpace: onActiveSpace)
    }
}
