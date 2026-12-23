import Foundation

/// What closing a folder's preview has to take away (GitHub #1527). The preview's panel hangs from the window of the
/// sidebar it opened from. The floating sidebar hides by leaving the screen, and a window that leaves takes its
/// children along and brings them back when it returns. Closing only took the preview away while it was on screen, so
/// one still open as the floating sidebar went (⌘S, the sidebar button) stayed hanging from it, came back with every
/// reveal, and nothing closed it again, not Escape, not a click elsewhere: only a restart of Cra.
public enum FolderPreviewPresence {
    /// Whether the pointer resting on a closed folder may open its preview. The preview's search field takes the keys as
    /// it opens, so none comes while a name in the sidebar is being typed: moving the pointer over another folder took
    /// the keys out of the name field (GitHub #2431). Nor while the sidebar moves or the Library covers it.
    public static func opensOnHover(naming: Bool, sidebarMoving: Bool, libraryShown: Bool) -> Bool {
        !naming && !sidebarMoving && !libraryShown
    }

    /// Whether closing has a panel to take away: a preview open, or its panel on screen or still hanging from a
    /// window (which may be off screen now and bring it back).
    public static func hasPanelToTakeAway(open: Bool, visible: Bool, attached: Bool) -> Bool {
        open || visible || attached
    }

    /// Whether the panel goes at once instead of fading: off screen there is nothing to fade, and a fade would leave it
    /// hanging from its window until the fade's end, long enough to come back with a sidebar revealed again.
    public static func goesAtOnce(visible: Bool) -> Bool { !visible }
}
