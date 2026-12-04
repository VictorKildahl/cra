import Foundation

/// What the sidebar's space header shows and what a click on it does.
///
/// Arc 1.176.0 (Toni's captures, 1 Dec 2026, and his side-by-side recording of 30 Nov): the header of a space with
/// something pinned folds and unfolds the pinned part on a click anywhere but the •••, the name included, and a
/// double-click there is two such clicks, as Arc 1.171's was (#39). Cra keeps its own double-click on that name: the
/// second click puts back what the first folded and renames (asked on X, 27 Nov 2026; Victor kept it, 4 Dec, over
/// Arc 1.176's). The pointer on it fills the row,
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
        /// Turn the name into a field, the name selected; `undoToggle` when the click before it, the first of a
        /// double-click, folded or unfolded the pinned part.
        case rename(undoToggle: Bool)
    }

    /// What a click on the row but the ••• does. With nothing pinned, one click renames (the second of a double-click
    /// lands in the field). With something pinned a click folds or unfolds, and a double-click on the name renames
    /// as a folder's does (ToggleRowClick): `clickCount` is AppKit's, `onName` the click is past the icon's box, and
    /// `firstClickToggled` this header's previous click folded or unfolded within the double-click interval.
    public func click(clickCount: Int, onName: Bool, firstClickToggled: Bool) -> Click {
        guard hasPinned else { return .rename(undoToggle: false) }
        switch ToggleRowClick.action(clickCount: clickCount, onName: onName, firstClickToggled: firstClickToggled) {
        case .toggle: return .toggle
        case .rename(let undo): return .rename(undoToggle: undo)
        }
    }
}
