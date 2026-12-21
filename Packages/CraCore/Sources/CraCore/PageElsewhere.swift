import Foundation

/// A page is on screen in one window at a time. Arc keeps a tab selected in every window that has it open: the window
/// in use holds the page and the others show a dimmed snapshot of it (`look`), until they are used again or nobody else shows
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

    /// How a window draws the snapshot of a page another window has (#2290). Arc 1.178, live 21 Dec 2026 (one tab selected
    /// in two windows, both captured by window id) and the reporter's capture of a dark space: the snapshot as it was,
    /// sharp, at 0.6 over the window's own backdrop. A white page read 231 229 212 over a 204 185 146 sidebar, black text
    /// 76 73 60; on a navy space the same 0.6 toward the sidebar's navy. Cra blurred it heavily over the page's own fill,
    /// which read as a broken or blank window. The full-screen video stand-in (Cra's own) keeps its blur.
    public struct Look: Equatable, Sendable {
        /// The snapshot's opacity over what is behind it.
        public var snapshotOpacity: Double
        /// The snapshot is blurred.
        public var blurs: Bool
        /// The card's page fill and bar step aside, so the window's backdrop shows through the snapshot.
        public var backdropShows: Bool
        public init(snapshotOpacity: Double, blurs: Bool, backdropShows: Bool) {
            (self.snapshotOpacity, self.blurs, self.backdropShows) = (snapshotOpacity, blurs, backdropShows)
        }
    }

    /// Arc's dimmed snapshot for a page another window has; the blurred stand-in for a video full screen on its Space.
    public static func look(videoAway: Bool) -> Look {
        videoAway ? Look(snapshotOpacity: 1, blurs: true, backdropShows: false)
            : Look(snapshotOpacity: 0.6, blurs: false, backdropShows: true)
    }

    /// Whether a window that shows pages after a change gives the focused one the keys. Only the window in use does:
    /// a window that gets its page back in the background, because the window in use switched away from it, took the
    /// keys with it and became the window in use itself. Then ⌘T opened there, ⌃Tab back to the tab blurred it in the
    /// window the person was in, and a click on its row there changed nothing until a click on the page (#1499, mareszhar).
    public static func focusesPage(requested: Bool, windowInUse: Bool) -> Bool { requested && windowInUse }
}
