import Foundation

/// Decision logic for restoring the last closed tab (⌘⇧T / ⌘Z, reopenClosedTab), matching Arc.
///
/// In Arc, closing an open pinned tab (⌘W or the close minus) unloads it and keeps it pinned in the sidebar.
/// Pressing ⌘⇧T ("Restore Last Closed Tab") brings back the tab closed last in reverse chronological order:
/// - A closed open pinned tab is restored to the URL and title it had when closed, and re-selected.
/// - An archived Today tab (or a pinned tab archived via ✕) is restored from the archive.
/// - A closed Peek window is reopened over its source tab.
/// - ⌘Z only: a favorite taken off with Remove Favorite goes back into the favorites where it was
///   (Arc's undo; asked for on X, 25 Nov 2026). ⇧⌘T leaves it out.
///
/// Whatever comes back is selected, as in Arc. Settings ▸ General ▸ "Reopen tabs without switching to them" (not in
/// Arc) leaves a tab closed while another tab was selected unselected (`Decision.selects`).
public enum ReopenClosedTab {
    public struct PaneState: Equatable, Sendable {
        public var id: UUID
        public var url: String?
        public var title: String?

        public init(id: UUID, url: String? = nil, title: String? = nil) {
            self.id = id
            self.url = url
            self.title = title
        }
    }

    public struct ClosedPinnedTab: Equatable, Sendable {
        public var id: UUID
        public var url: String?
        public var title: String?
        public var paneStates: [PaneState]
        public var closedAt: Date

        public init(id: UUID, url: String? = nil, title: String? = nil, paneStates: [PaneState] = [], closedAt: Date) {
            self.id = id
            self.url = url
            self.title = title
            self.paneStates = paneStates
            self.closedAt = closedAt
        }
    }

    public struct ClosedPeek: Equatable, Sendable {
        public var url: String
        public var tabID: UUID?
        public var closedAt: Date
        /// Its page's back and forward list, which it comes back with, as in Arc (#2320). In memory only.
        public private(set) var history: PageHistory?

        public init(url: String, tabID: UUID?, closedAt: Date) {
            self.url = url
            self.tabID = tabID
            self.closedAt = closedAt
        }

        /// The page answers with its list a moment after the Peek starts to close. It's taken only while this is still the
        /// close it was asked for: another Peek may have closed since, or ⇧⌘T brought this one back.
        public mutating func take(_ history: PageHistory?, ofCloseAt date: Date) {
            guard closedAt == date, let history else { return }
            self.history = history
        }
    }

    public struct ArchivedTab: Equatable, Sendable {
        public var id: UUID
        public var archivedAt: Date

        public init(id: UUID, archivedAt: Date) {
            self.id = id
            self.archivedAt = archivedAt
        }
    }

    /// A favorite (a tab or a split) taken off with Remove Favorite, `id` its sidebar item.
    public struct RemovedFavorite: Equatable, Sendable {
        public var id: UUID
        public var removedAt: Date

        public init(id: UUID, removedAt: Date) {
            self.id = id
            self.removedAt = removedAt
        }
    }

    public enum Restoration: Equatable, Sendable {
        case pinned(id: UUID, url: String?, title: String?, paneStates: [PaneState])
        case peek(url: String, tabID: UUID?)
        case archived(UUID)
        case favorite(UUID)

        public var tabID: UUID? {
            switch self {
            case .pinned(let id, _, _, _): return id
            case .peek(_, let tabID): return tabID
            case .archived(let id): return id
            case .favorite(let id): return id
            }
        }
    }

    public struct Decision: Equatable, Sendable {
        public var restoration: Restoration
        public var remainingPinned: [ClosedPinnedTab]
        public var remainingPeek: ClosedPeek?
        /// Whether the tab that comes back is selected. False only for a tab closed while another tab was selected,
        /// with "Reopen tabs without switching to them" on: the selected tab stays selected.
        public var selects: Bool

        public init(restoration: Restoration, remainingPinned: [ClosedPinnedTab], remainingPeek: ClosedPeek?, selects: Bool = true) {
            self.restoration = restoration
            self.remainingPinned = remainingPinned
            self.remainingPeek = remainingPeek
            self.selects = selects
        }
    }

    /// Determines which closed item to restore and returns the updated state.
    ///
    /// - Parameters:
    ///   - closedPinned: stack of closed pinned tabs, newest first.
    ///   - closedPeek: the last closed Peek, if any.
    ///   - archived: archived tabs, newest first.
    ///   - isPinnedTabAvailable: whether a pinned tab ID still exists in the sidebar.
    ///   - isTabSelected: whether a tab ID is already currently selected in the window.
    ///   - isInCurrentSpace: Settings ▸ Tabs ▸ "Reopen tabs from this Space only" (#601, not in Arc):
    ///     whether a tab ID belongs to the window's space. Given, only this space's closed tabs come
    ///     back; the others stay for their own space, and with none here nothing is reopened. Nil is
    ///     Arc's: the tab closed last in any space, switching to it.
    ///   - removedFavorite: the favorite removed last, given by ⌘Z only. It comes back when nothing
    ///     was closed after it; a space's own favorite is archived at the same moment, and the
    ///     removal wins that tie, so it goes back into the favorites and not into Pinned.
    ///   - wasClosedUnselected: Settings ▸ General ▸ "Reopen tabs without switching to them" (not in Arc):
    ///     whether an archived tab ID was closed while another tab was selected, with its ✕ on a row the pointer
    ///     was on. Given, such a tab comes back in its place unselected (`Decision.selects`), and a tab
    ///     that was selected when it closed comes back selected. Nil is Arc's: whatever comes back is selected.
    ///     A pinned tab is on `closedPinned` only when it was open, so it always comes back selected.
    public static func next(
        closedPinned: [ClosedPinnedTab],
        closedPeek: ClosedPeek?,
        archived: [ArchivedTab],
        isPinnedTabAvailable: (UUID) -> Bool = { _ in true },
        isTabSelected: (UUID) -> Bool = { _ in false },
        isInCurrentSpace: ((UUID) -> Bool)? = nil,
        removedFavorite: RemovedFavorite? = nil,
        wasClosedUnselected: ((UUID) -> Bool)? = nil
    ) -> Decision? {
        let inSpace = isInCurrentSpace ?? { _ in true }
        var pinned = closedPinned
        // Prune pinned tabs that were removed from the sidebar or are already currently selected,
        // down to the newest one this space can reopen; another space's stay where they are.
        var pinnedIndex: Int?
        var i = 0
        while i < pinned.count {
            let entry = pinned[i]
            if !isPinnedTabAvailable(entry.id) || isTabSelected(entry.id) {
                pinned.remove(at: i)
            } else if !inSpace(entry.id) {
                i += 1
            } else {
                pinnedIndex = i
                break
            }
        }

        let pinnedCandidate = pinnedIndex.map { pinned[$0] }
        let peekCandidate = closedPeek.flatMap { peek in isInCurrentSpace == nil || peek.tabID.map(inSpace) == true ? peek : nil }
        let archivedCandidate = archived.first { inSpace($0.id) }

        guard pinnedCandidate != nil || peekCandidate != nil || archivedCandidate != nil || removedFavorite != nil else {
            return nil
        }

        let pinnedDate = pinnedCandidate?.closedAt ?? .distantPast
        let peekDate = peekCandidate?.closedAt ?? .distantPast
        let archivedDate = archivedCandidate?.archivedAt ?? .distantPast

        if let fav = removedFavorite, fav.removedAt.isAtOrAfter(max(pinnedDate, peekDate, archivedDate)) {
            return Decision(restoration: .favorite(fav.id), remainingPinned: pinned, remainingPeek: closedPeek)
        }
        if let pinnedIndex, pinnedDate.isAtOrAfter(peekDate) && pinnedDate.isAtOrAfter(archivedDate) {
            let chosen = pinned.remove(at: pinnedIndex)
            return Decision(
                restoration: .pinned(id: chosen.id, url: chosen.url, title: chosen.title, paneStates: chosen.paneStates),
                remainingPinned: pinned,
                remainingPeek: closedPeek
            )
        } else if let peek = peekCandidate, peekDate.isAtOrAfter(archivedDate) {
            return Decision(restoration: .peek(url: peek.url, tabID: peek.tabID), remainingPinned: pinned, remainingPeek: nil)
        } else if let arch = archivedCandidate {
            return Decision(restoration: .archived(arch.id), remainingPinned: pinned, remainingPeek: closedPeek, selects: wasClosedUnselected?(arch.id) != true)
        }

        return nil
    }
}
