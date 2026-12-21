import Foundation

/// A page is on screen in one window at a time. Arc keeps a tab selected in every window that has it open: the window
/// in use holds the page and the others show a dimmed snapshot of it (`standIn`), until they are used again or nobody else shows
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

    /// How a pane card stands in for its page while the page is somewhere else.
    public struct StandIn: Equatable, Sendable {
        /// The snapshot's blur radius as a fraction of its width; 0 shows it sharp.
        public var blur: Double
        /// How much black lies over the snapshot.
        public var dim: Double
        /// Whether a card over the snapshot says where the page is, with its buttons.
        public var card: Bool
    }

    /// A tab another window has: Arc's snapshot, sharp under a 40% dark tint, and no card; a click in the window brings
    /// the page back (#2290, from an Arc screenshot: its page's white reads 160,157,164 and its ground 34,36,41 reads
    /// 27,26,36, 60% of the page). Cra had blurred it hard and put an "Open in another window" card over it, which people
    /// found distracting. Until the page's capture at its full size comes back, the tab switcher's thumbnail stands in,
    /// blurred as before: sharp, its 316 pixels across would show. A full-screen video in its own Space (Settings ▸
    /// Advanced, not in Arc) keeps its look: Cra's blur and its card, which say where the video went and how to leave
    /// full screen.
    public static func standIn(videoInItsOwnSpace: Bool, fullSize: Bool) -> StandIn {
        // As before #2290: its card dims the snapshot itself (PageStandInCard).
        if videoInItsOwnSpace { return StandIn(blur: 0.03, dim: 0, card: true) }
        return StandIn(blur: fullSize ? 0 : 0.03, dim: 0.4, card: false)
    }
}
