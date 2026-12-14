import Foundation

/// A page is on screen in one window at a time. Arc keeps a tab selected in every window that has it open: the window
/// in use holds the page and the others show a blurred snapshot of it, until they are used again or nobody else shows
/// it any more (GitHub #1499: Arc unblurs the moment the other window switches to another tab; Cra kept the blur for as
/// long as that window still held the page in the background).
public enum PageElsewhere {
    /// One browser window's part, in the windows' saved order.
    public struct Window: Equatable, Sendable {
        public var id: UUID
        /// The tab is among the window's shown panes (its selected tab, or a pane of its split).
        public var shows: Bool
        /// The window holds the tab's live page, shown or kept in the background.
        public var holdsPage: Bool
        public init(id: UUID, shows: Bool, holdsPage: Bool) {
            self.id = id
            self.shows = shows
            self.holdsPage = holdsPage
        }
    }

    /// Whether `window` shows the tab's blurred snapshot rather than its page.
    public static func blurs(in window: UUID, windows: [Window], activeWindow: UUID?) -> Bool {
        if window == activeWindow || windows.contains(where: { $0.id == window && $0.holdsPage }) { return false }
        // Another window shows the page: it keeps it. One that holds it but has switched away gives it up.
        if windows.contains(where: { $0.id != window && $0.shows && $0.holdsPage }) { return true }
        let showing = windows.filter(\.shows)
        // The page goes to the window in use; otherwise to the first window showing it.
        if showing.contains(where: { $0.id == activeWindow }) { return true }
        return showing.first.map { $0.id != window } ?? false
    }

    /// Whether a window that shows pages after a change gives the focused one the keys. Only the window in use does:
    /// a window that gets its page back in the background, because the window in use switched away from it, took the
    /// keys with it and became the window in use itself. Then ⌘T opened there, ⌃Tab back to the tab blurred it in the
    /// window the person was in, and a click on its row there changed nothing until a click on the page (#1499, mareszhar).
    public static func focusesPage(requested: Bool, windowInUse: Bool) -> Bool { requested && windowInUse }
}
