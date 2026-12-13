import CoreGraphics
import Foundation

/// What the sidebar's list scrolls into view by itself, and how far (SpaceListView). Arc 1.171 brings the row that
/// becomes active into view, whatever made it active. Arc 1.177 and Dia 1.61 also bring in the row of a tab made behind
/// the page, as a ⌘-click or a middle click makes it, and the selection stays (measured 11 Dec 2026; Arc's
/// `SidebarScrollToItemRequest`). Without that, on a long list scrolled away from it, the new tab came in out of sight
/// and the click looked like it did nothing. Both scroll as little as shows the whole row, and not while a row is dragged.
public enum SidebarReveal {
    /// Whether a tab made behind the page asks the list to show its row: it went to the space the window shows, and the
    /// sidebar is out. With the sidebar hidden, or for another space, BackgroundTabToast's toast says it instead.
    public static func showsOpenedTab(sidebarVisible: Bool, tabSpace: UUID?, shownSpace: UUID) -> Bool {
        sidebarVisible && tabSpace == shownSpace
    }

    /// The item whose row stands for `id`: its own row, else the nearest folder or group above it that has one, a closed
    /// ⌘-click group for a tab inside it. nil when none has a row.
    public static func shownItem(for id: UUID, parent: (UUID) -> UUID?, hasRow: (UUID) -> Bool) -> UUID? {
        var at: UUID? = id
        while let item = at {
            if hasRow(item) { return item }
            at = parent(item)
        }
        return nil
    }

    /// The row the list brings into view after its rows change: the active row when it is a new one, else the row of a
    /// tab made behind the page since the last change. nil for neither, and while a row is dragged.
    public static func row<Key: Equatable>(active: Key?, lastActive: Key?, openedBehind: Key?, dragging: Bool) -> Key? {
        guard !dragging else { return nil }
        if let active, active != lastActive { return active }
        return openedBehind
    }

    /// The list's scroll origin that shows the whole row from `top` to `bottom` (document points, y down): as little a
    /// move as does it, so the row lands on the top or the bottom edge, within the document. nil when the row shows
    /// whole already, or the move is under half a point.
    public static func origin(top: CGFloat, bottom: CGFloat, shownTop: CGFloat, shownHeight: CGFloat,
                              documentHeight: CGFloat) -> CGFloat? {
        guard shownHeight > 0 else { return nil }
        let y: CGFloat
        if top < shownTop {
            y = top
        } else if bottom > shownTop + shownHeight {
            y = bottom - shownHeight
        } else {
            return nil
        }
        let clamped = min(max(0, y), max(0, documentHeight - shownHeight))
        return abs(clamped - shownTop) > 0.5 ? clamped : nil
    }
}
