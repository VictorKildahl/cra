import CoreGraphics

/// The rows of a folder's preview (Arc 1.171, docs/arc-reverse-engineering.md "Folder previews"):
/// the first 4 pt under the search field's hairline, one every 45 pt, scrolling past six.
/// One row at a time is under the pointer, and the list works out which from where the pointer is
/// each time either moves. Rows that tracked the pointer themselves kept their highlight when the
/// list scrolled under a still pointer, as AppKit sent no exit, and lit several at once (#544).
public enum FolderPreviewRows {
    public static let listInset: CGFloat = 4
    public static let rowPitch: CGFloat = 45

    /// The row under the pointer, `y` points down the list's shown part with the list scrolled
    /// `offset` points: nil above the first row, below the last, or off the list.
    public static func row(atY y: CGFloat, offset: CGFloat, height: CGFloat, count: Int) -> Int? {
        guard y >= 0, y < height else { return nil }
        let down = y + offset - listInset
        guard down >= 0 else { return nil }
        let i = Int((down / rowPitch).rounded(.down))
        return i < count ? i : nil
    }

    /// The row nearest to `row`, among the `tabs` shown tabs and, when a group's preview has one (`adds`), Dia's + row
    /// after them: where the selection stays when a search changes the list, the keys reaching every row a click does,
    /// and a search that finds no tab leaving the + row as row 0. Nil when the preview shows no row. ↑↓ step (`step`).
    public static func keyboardRow(_ row: Int, tabs: Int, adds: Bool) -> Int? {
        let count = tabs + (adds ? 1 : 0)
        return count > 0 ? min(max(0, row), count - 1) : nil
    }

    /// The row ↑ (`by` -1) or ↓ (`by` 1) selects from `row`: the next one, and past either end round to the other, so ↓ on
    /// the last row goes back to the first and ↑ on the first to the last, as Arc 1.178's folder preview does (measured
    /// live, #1879). Nil when the preview shows no row.
    public static func step(from row: Int, by delta: Int, tabs: Int, adds: Bool) -> Int? {
        let count = tabs + (adds ? 1 : 0)
        guard count > 0 else { return nil }
        return ((min(max(0, row), count - 1) + delta) % count + count) % count
    }

    /// What ↩ does on the keyboard's row.
    public enum Pick: Equatable, Sendable {
        /// The shown tab at this index comes to the front.
        case tab(Int)
        /// The + row: a new tab at the group's end, as a click on it opens.
        case newTab
    }

    /// ↩ on `row`: its tab, the + row's new tab, or nil past the rows.
    public static func pick(_ row: Int, tabs: Int, adds: Bool) -> Pick? {
        if row >= 0, row < tabs { return .tab(row) }
        return adds && row == tabs ? .newTab : nil
    }
}
