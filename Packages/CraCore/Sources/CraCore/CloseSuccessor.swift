/// The tab shown after the selected one closes (GitHub #105, #1443). Arc 1.171, offline copy driven through its menus,
/// 2 Nov 2026, and Arc 1.176.1, 9 Dec 2026:
/// - A Today tab first hands over by its links (Arc 1.177, Dia 1.60, 10 Dec 2026): ⌘W on it after a ⌘-click in it shows
///   the first tab a link opened, and ⌘W on that tab goes back to it, also after other tabs were shown.
/// - Arc goes back to the tab shown just before, if that one still has a page: not when it was closed (a pinned tab ⌘W
///   unloaded) or hasn't loaded since launch, nor to the pinned tab the closed one was opened from. Only that one tab counts in
///   Arc. Cra walks further back (Victor, 9 Dec 2026, #1443, Cra's own): through the tabs the window showed before,
///   newest first, to the first that still has a page in the same space, as a Favorite's ⌘W does in Arc (#870). So
///   pinned P1 → pinned P2 → new tab, close it → P2, close P2 → P1, where Arc shows nothing. "Shown before" is per
///   window and includes a space switch: a tab left in another space is skipped. Closing one pane of a split keeps the
///   split on screen.
/// - Otherwise an unpinned tab hands over to its neighbour among the Today rows on screen, the one
///   above first, loaded or not: an open folder's tabs count, a closed folder's don't. A pinned
///   tab or favorite hands over to nothing, and so does the last tab.
public enum CloseSuccessor {
    public enum Direction: String, Codable, Sendable {
        case above, below
    }

    /// Discussion #1807: keep reading in the chosen direction even as new links arrive. At either
    /// end take the only neighbour. With none, keep the usual handover (including a return to a pin).
    public static func inSidebarOrder<ID: Equatable>(closing: ID, list: [ID], prefer: Direction = .below) -> ID? {
        guard list.count > 1, let i = list.firstIndex(of: closing) else { return nil }
        if i == 0 { return list[1] }
        if prefer == .above || i == list.count - 1 { return list[i - 1] }
        return list[i + 1]
    }

    /// Before the walk back, a Today tab hands over by its links, as Arc 1.177 and Dia 1.60 do (10 Dec 2026): to the first
    /// tab a link in it opened (a ⌘-click), else to the tab whose link opened it, also after other tabs were shown. Each
    /// counts only as a row of `list` that `counts`, so a pinned tab or Favorite, which has no `list`, walks back as before,
    /// and so does a tab a pinned tab opened (Arc 1.171, #105).
    ///
    /// - Parameters:
    ///   - opened: the tabs links in `closing` opened (TabData.referrerID), in the order they opened.
    ///   - openedFrom: the tab whose link opened `closing`.
    ///   - shownBefore: the tabs this window showed before `closing`, newest first (ShownTabs).
    ///   - counts: whether a tab is one to go back to: still open, in the same space, with its page loaded and not a
    ///     Favorite closed with ⌘W (`counts(hasPage:closedWithCmdW:)`).
    ///   - list: the Today tabs shown as rows, top to bottom, `closing` among them; empty for a
    ///     pinned tab.
    public static func next<ID: Equatable>(closing: ID, opened: [ID] = [], openedFrom: ID? = nil, shownBefore: [ID],
                                           counts: (ID) -> Bool, list: [ID]) -> ID? {
        let byLink = opened + (openedFrom.map { [$0] } ?? [])
        if let link = byLink.first(where: { $0 != closing && list.contains($0) && counts($0) }) { return link }
        if let back = shownBefore.first(where: { $0 != closing && counts($0) }) { return back }
        guard let i = list.firstIndex(of: closing) else { return nil }
        if i > 0 { return list[i - 1] }
        return i + 1 < list.count ? list[i + 1] : nil
    }

    /// What closing a pinned tab or Favorite does: ⌘W, or Close Tab in its own right-click menu.
    public enum PinnedClose: Equatable, Sendable {
        /// Deselected, its page left running: a silent Favorite (Arc 1.173.1, #740: a page's load time and counter carried
        /// on after ⌘W and a click back, and its server saw no second load). Arc's WindowDeselectItemsConfiguration.
        case deselectKeepingPage
        /// Deselected, and taken back to its pinned page in the background, staying loaded: a silent Favorite away from its
        /// pinned page (Arc 1.174.2, #804: the pinned page loaded hidden at the moment of ⌘W, and a click showed that load).
        case deselectGoingHome
        /// Unloaded back to its pinned page: a pinned tab in the list, as in Arc.
        case unloadToPinnedPage
    }

    /// `fromItsMenu`: Close Tab in the Favorite's right-click menu, which closes it in Arc 1.173.1: its page is let go and
    /// a click on the Favorite loads it again. Only ⌘W keeps it running (#740). The menu offers Close Tab only while
    /// the Favorite is shown or loaded, so it is the one way to let a Favorite's page go by hand.
    /// `audible`: the page is making sound. Arc 1.174.2 lets such a Favorite go on ⌘W too, so a video in it stops: the
    /// page got `pagehide` at once and a click loaded it afresh, where a page without sound ran on (#803, 25 Nov 2026).
    /// `awayFromPinnedPage`: the Favorite has moved off its pinned page. Arc 1.174.2 takes a silent one back there on ⌘W,
    /// in the background, so a click on it shows its pinned page without a new load (#804, 25 Nov 2026).
    public static func pinnedClose(isFavorite: Bool, fromItsMenu: Bool = false, audible: Bool = false,
                                   awayFromPinnedPage: Bool = false) -> PinnedClose {
        guard isFavorite, !fromItsMenu, !audible else { return .unloadToPinnedPage }
        return awayFromPinnedPage ? .deselectGoingHome : .deselectKeepingPage
    }

    /// Whether a tab counts as one a close can go back to: its page is loaded and it isn't a Favorite closed with ⌘W. Such a
    /// Favorite keeps its page (#740) but is closed, as Arc's ⌃Tab shows (#784): before 0.1.56 ⌘W unloaded it, so it never
    /// counted, and since then repeated ⌘W on Favorites bounced between the two newest (#870).
    public static func counts(hasPage: Bool, closedWithCmdW: Bool) -> Bool {
        hasPage && !closedWithCmdW
    }

    /// A Favorite ⌘W only deselects (#740, #804): the tab to show instead. Arc goes back through the Favorites visited
    /// before, one further with each ⌘W (Discord report, 26 Nov 2026, #870), so this walks the tabs the window showed
    /// before, newest first (`shownBefore`, ShownTabs), to the first that `counts` (loaded, not closed with ⌘W, in the
    /// same space), else nothing. A Favorite split still hands over to nothing, as a pinned split does (Arc 1.171).
    public static func afterDeselectedFavorite<ID: Equatable>(closing: ID, isSplit: Bool, shownBefore: [ID],
                                                             counts: (ID) -> Bool) -> ID? {
        afterPinned(closing: closing, isSplit: isSplit, shownBefore: shownBefore, counts: counts)
    }

    /// A pinned tab or favorite closing (it unloads): back through the tabs shown before to the first that `counts`,
    /// else nothing (#1443). A pinned split hands over to nothing even then (Arc 1.171).
    public static func afterPinned<ID: Equatable>(closing: ID, isSplit: Bool, shownBefore: [ID], counts: (ID) -> Bool) -> ID? {
        isSplit ? nil : next(closing: closing, shownBefore: shownBefore, counts: counts, list: [])
    }
}

/// The tabs a window showed before the one on screen, newest first, each once: where a Favorite's ⌘W walks back to
/// (CloseSuccessor.afterDeselectedFavorite, #870). Not saved: after a relaunch none of them has a page.
public struct ShownTabs<ID: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var newestFirst: [ID] = []
    public let limit: Int

    public init(limit: Int = 50) { self.limit = limit }

    /// The window moved off `id`: it's the newest tab shown before.
    public mutating func left(_ id: ID) {
        newestFirst.removeAll { $0 == id }
        newestFirst.insert(id, at: 0)
        if newestFirst.count > limit { newestFirst.removeLast(newestFirst.count - limit) }
    }

    /// `old` became `new` (a sync merge giving an item another id): it keeps its place.
    public mutating func replace(_ old: ID, with new: ID) {
        guard newestFirst.contains(old) else { return }
        newestFirst.removeAll { $0 == new }
        if let i = newestFirst.firstIndex(of: old) { newestFirst[i] = new }
    }
}
