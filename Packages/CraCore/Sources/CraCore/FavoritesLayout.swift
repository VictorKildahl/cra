import CoreGraphics

/// Where a space's favorite tiles go in a grid `width` points wide (the sidebar less 8 pt each side).
///
/// Arc 1.171 (AX frames, 1–9 favorites at sidebar widths 100–347, 31 Oct): at most as many
/// columns (up to four) as keep a tile at least as wide as it is tall (47 pt), then the fewest
/// that need no more rows: one favorite fills the row, five go 3 + 2, nine 3 × 3, four at
/// 200 pt 2 × 2 (#29). A short last row keeps the tile width, from the left.
///
/// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988, tronic1983's patch; not in Arc, off by
/// default, `TabSize.narrow`): tiles at least 32 pt wide and 6 pt apart, as many columns as fit (up to four)
/// however many favorites there are, so a 165 pt sidebar keeps four per row; a tile is as tall as it is wide,
/// up to the Tab height's tile. From 222 to 228 pt (at Arc's Tab height) the rows open to Arc's 8 pt apart a point at a
/// time, so where Arc's grid fits four tiles too, the list under them sits where Arc's does.
///
/// Settings ▸ Tabs ▸ Favorites per row (Discord #help, Abid, 8 Dec 2026; not in Arc): Arc never puts more than four
/// side by side, however wide the sidebar. Set to 5–8, the grid is the narrow sidebar's (32 pt tiles at least, 6 pt
/// apart, square while narrower than tall, no evening out of the rows) with that many columns at most, as many as the
/// width fits: a 230 pt sidebar fits five, Arc's widest (500 pt) eight.
///
/// Settings ▸ Tabs ▸ "Stretch the last row of favorites" (Discussions #1456, as in Zen; not in Arc, off by default,
/// `TabSize.stretchLastFavoritesRow`): a short last row's tiles share the whole width, with the grid's gap and row
/// height, so 4 + 4 + 2 ends in two half-width tiles. The full rows and the grid's height stay as they are.
public struct FavoritesLayout: Equatable {
    public static let tileHeight: CGFloat = 47
    public static let gap: CGFloat = 8
    /// A narrow sidebar's tiles (Discussions #988).
    public static let narrowGap: CGFloat = 6
    public static let narrowMinTileWidth: CGFloat = 32
    /// Arc's most favorites per row, and what Settings ▸ Tabs ▸ Favorites per row offers past it.
    public static let arcPerRow = 4
    public static let perRowRange: ClosedRange<Int> = 4...8

    /// A stored Favorites per row as the grid uses it: within `perRowRange`.
    public static func clampedPerRow(_ n: Int) -> Int { min(perRowRange.upperBound, max(perRowRange.lowerBound, n)) }

    public let count: Int
    public let width: CGFloat
    /// A lower Tab height (Discussions #637, `TabSize.tileHeight`) makes the tiles shorter, not narrower: the
    /// columns stay Arc's.
    public let size: TabSize

    public init(count: Int, width: CGFloat, size: TabSize = .arc) {
        self.count = count
        self.width = width
        self.size = size
    }

    public init(count: Int, width: CGFloat, density: SidebarDensity) {
        self.init(count: count, width: width, size: TabSize(height: density.tabHeight))
    }

    /// The narrow sidebar's grid: "Fit more in a narrow sidebar" on, or Favorites per row past Arc's four.
    public var dense: Bool { size.narrow || size.favoritesPerRow > Self.arcPerRow }

    /// The space between two tiles side by side.
    public var spacing: CGFloat { dense ? Self.narrowGap : Self.gap }

    /// The space between two rows.
    public var rowSpacing: CGFloat {
        guard dense, size.favoritesPerRow == Self.arcPerRow else { return spacing }
        // What four full-height tiles leave over: the rows open only once the tiles have stopped growing, so nothing jumps.
        let n = CGFloat(Self.arcPerRow)
        let left = (width - n * max(Self.tileHeight, size.tileHeight)) / (n - 1)
        return min(Self.gap, max(Self.narrowGap, left.rounded(.down)))
    }

    /// A tile's height: Arc's 47 at Arc's tab height, 36 at 32 (`TabSize.tileHeight`). In a narrow sidebar's
    /// grid, its width when that is less, so the tiles stay square.
    public var rowHeight: CGFloat { dense ? min(size.tileHeight, tileWidth.rounded(.down)) : size.tileHeight }

    public var columns: Int {
        let dense = dense, gap = spacing, least = dense ? Self.narrowMinTileWidth : Self.tileHeight
        let widest = (1...size.favoritesPerRow).last { (width - CGFloat($0 - 1) * gap) / CGFloat($0) >= least } ?? 1
        guard count > 0, !dense else { return widest }
        let rows = (count + widest - 1) / widest
        return (count + rows - 1) / rows
    }

    public var rows: Int { (count + columns - 1) / columns }

    /// A full row's tile; a stretched short last row's is `tileWidth(inRow:)`.
    public var tileWidth: CGFloat { (width - CGFloat(columns - 1) * spacing) / CGFloat(columns) }

    /// A tile's width in `row`: the grid's, or a short last row's share of the whole width with Stretch the last row
    /// of favorites on (Discussions #1456).
    public func tileWidth(inRow row: Int) -> CGFloat {
        let tiles = count - row * columns
        guard size.stretchLastFavoritesRow, row == rows - 1, tiles < columns else { return tileWidth }
        return (width - CGFloat(tiles - 1) * spacing) / CGFloat(tiles)
    }

    /// The tiles' height, 0 with no favorites.
    public var gridHeight: CGFloat {
        rows == 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowSpacing
    }

    public func frame(at index: Int) -> CGRect {
        let n = columns
        let r = index / n, c = index % n, cw = tileWidth(inRow: r)
        // Arc puts each tile on a half point (84.75 → 85 at 347 pt).
        let x = (CGFloat(c) * (cw + spacing) * 2).rounded() / 2
        return CGRect(x: x, y: CGFloat(r) * (rowHeight + rowSpacing), width: cw, height: rowHeight)
    }

    /// The slot a tile dragged over the grid would land in: the one under `point`, a gap going to
    /// the nearer side, a point past the last tile to the last slot (#176). This grid counts the
    /// open slot among its tiles.
    public func slot(at point: CGPoint) -> Int {
        guard count > 0 else { return 0 }
        let row = min(max(Int(((point.y + rowSpacing / 2) / (rowHeight + rowSpacing)).rounded(.down)), 0), rows - 1)
        let column = min(max(Int(((point.x + spacing / 2) / (tileWidth(inRow: row) + spacing)).rounded(.down)), 0), columns - 1)
        return min(row * columns + column, count - 1)
    }

    /// Where the tile at `index` goes while slot `open` is held for a drop: the tiles from the
    /// open slot on move one slot along, so the grid reads as if the dragged tile were in it.
    public static func slot(ofTile index: Int, opening open: Int?) -> Int {
        guard let open, index >= open else { return index }
        return index + 1
    }
}
