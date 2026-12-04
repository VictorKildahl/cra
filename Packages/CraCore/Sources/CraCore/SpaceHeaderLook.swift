import Foundation

/// What the sidebar's space header shows and what a click on it does.
///
/// Arc 1.176.0 (Toni's captures, 1 Dec 2026, and his side-by-side recording of 30 Nov): the header of a space with
/// something pinned folds and unfolds the pinned part on a click anywhere but the •••, the name included, and a
/// double-click there is two such clicks, never a rename, as Arc 1.171's did (#39). The pointer on it fills the row,
/// puts the chevron (pointing down, right while folded) in the icon's place and shows the •••. A space with nothing
/// pinned has nothing to fold: one click on its name selects the name in place with Done at the end, and the pointer
/// brings the ••• alone, with no fill and no chevron. A space without an icon has its name at the row's edge, and
/// the chevron, when it comes, takes the icon's place and moves the name after it.
///
/// Folded, a space without an icon keeps the chevron at rest (Arc 1.171); one with an icon shows the icon at rest
/// and the chevron only under the pointer (X DM, 4 Nov).
public struct SpaceHeaderLook: Equatable, Sendable {
    public var hasIcon: Bool
    /// The space has something pinned, above the line.
    public var hasPinned: Bool
    /// The pinned part is folded.
    public var collapsed: Bool
    /// The pointer is on the row, its menu is open, its name is being edited or a tab is dragged over it.
    public var lit: Bool

    public init(hasIcon: Bool, hasPinned: Bool, collapsed: Bool, lit: Bool) {
        self.hasIcon = hasIcon
        self.hasPinned = hasPinned
        self.collapsed = collapsed
        self.lit = lit
    }

    /// The row's rounded fill.
    public var showsFill: Bool { hasPinned && lit }

    /// The chevron, in the icon's place.
    public var showsChevron: Bool { hasPinned && (lit || collapsed && !hasIcon) }

    /// The icon's box at the row's start holds the icon or the chevron, and the name starts after it. Without
    /// either, the name starts at the row's edge.
    public var showsIconBox: Bool { hasIcon || showsChevron }

    public enum Click: Equatable, Sendable {
        /// Fold or unfold the pinned part.
        case toggle
        /// Turn the name into a field, the name selected.
        case rename
    }

    /// What each click on the row but the ••• does, a double-click's second click too.
    public var click: Click { hasPinned ? .toggle : .rename }
}
