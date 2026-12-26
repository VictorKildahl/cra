import CoreGraphics

/// How tall a sidebar list's document is: its rows, then Arc's ~121 pt of empty space after the last one, and never
/// shorter than the list itself, so the empty space below a short list still takes drops and clicks. Arc's legacy
/// scroller shows only while the list overflows (#48), so the height follows the list's height as it is now: one
/// kept from a taller sidebar made a list of one tab overflow, with a knob nearly as tall as the sidebar (#1319).
public enum SidebarListHeight {
    public static let spaceAfterLastRow: CGFloat = 121

    /// A list that gets shorter keeps what it shows: `shownTop` is how far it is scrolled and `current` its document's
    /// height now. Rows that left near the end (a group or folder that closes) took the document up with them, the clip
    /// view moved its origin up by as much to fit, and the header under the pointer and every row above it jumped down
    /// while the rows below slid up. The document stays as tall as the bottom of what shows instead, so only the rows
    /// below move, and the room goes as the list scrolls back up. What shows never makes it taller, so a rubber band past
    /// the end springs back; and once no row is left in what shows, the list moves up to its rows as before.
    public static func document(contentBottom: CGFloat, visible: CGFloat, shownTop: CGFloat = 0, current: CGFloat = 0) -> CGFloat {
        let fit = max(contentBottom + spaceAfterLastRow, visible)
        guard contentBottom > shownTop else { return fit }
        return max(fit, min(shownTop + visible, current))
    }

    /// Whether rows are hidden past the list's top and bottom edges, which is when Arc draws a line there (the empty space
    /// after the last row doesn't count). `shownTop` is how far the list is scrolled.
    public static func hidesRows(contentBottom: CGFloat, visible: CGFloat, shownTop: CGFloat) -> (above: Bool, below: Bool) {
        (shownTop > 0.5, contentBottom - shownTop > visible + 0.5)
    }

    public static func overflows(contentBottom: CGFloat, visible: CGFloat) -> Bool {
        document(contentBottom: contentBottom, visible: visible) > visible
    }
}
