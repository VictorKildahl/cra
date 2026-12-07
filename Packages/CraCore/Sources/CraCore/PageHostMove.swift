/// How the engine's window that holds a profile's pages (PageHostStrip) moves to another Cra window (GitHub #1343).
/// It rides as a child of the window whose page is in use, so the first page shown in a second window takes it from
/// the first: the bridge removes it from the old window and adds it to the new one. Added while still on screen where
/// the old window left it, among that window's own children, AppKit's regrouping put the new window's whole group
/// back behind the old window: ⌘N, a search typed in its bar, and the window before came in front of the new tab.
/// Taken off screen first, it joins the new window above it and nothing else moves.
public enum PageHostMove {
    /// Whether a page host window goes off screen before it is added to a window: it is on screen and belongs to no
    /// window, as between the bridge's removeChildWindow from the old window and addChildWindow to the new one.
    /// One that already rides with a window is moved by AppKit with it; one off screen has nothing to regroup.
    public static func ordersOutBeforeJoining(isPageHost: Bool, hasParent: Bool, onScreen: Bool) -> Bool {
        isPageHost && !hasParent && onScreen
    }
}
