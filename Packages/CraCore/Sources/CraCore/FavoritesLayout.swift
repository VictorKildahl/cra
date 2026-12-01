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
/// up to the Tab height's tile.
public struct FavoritesLayout: Equatable {
    public static let tileHeight: CGFloat = 47
    public static let gap: CGFloat = 8
    /// A narrow sidebar's tiles (Discussions #988).
    public static let narrowGap: CGFloat = 6
    public static let narrowMinTileWidth: CGFloat = 32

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

    /// The space between two tiles, across and down.
    public var spacing: CGFloat { size.narrow ? Self.narrowGap : Self.gap }

    /// A tile's height: Arc's 47 at Arc's tab height, 36 at 32 (`TabSize.tileHeight`). In a narrow sidebar's
    /// grid, its width when that is less, so the tiles stay square.
    public var rowHeight: CGFloat { size.narrow ? min(size.tileHeight, tileWidth.rounded(.down)) : size.tileHeight }

    public var columns: Int {
        let narrow = size.narrow, gap = spacing, least = narrow ? Self.narrowMinTileWidth : Self.tileHeight
        let widest = (1...4).last { (width - CGFloat($0 - 1) * gap) / CGFloat($0) >= least } ?? 1
        guard count > 0, !narrow else { return widest }
        let rows = (count + widest - 1) / widest
        return (count + rows - 1) / rows
    }

    public var rows: Int { (count + columns - 1) / columns }

    public var tileWidth: CGFloat { (width - CGFloat(columns - 1) * spacing) / CGFloat(columns) }

    /// The tiles' height, 0 with no favorites.
    public var gridHeight: CGFloat {
        rows == 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * spacing
    }

    public func frame(at index: Int) -> CGRect {
        let n = columns, cw = tileWidth
        let r = index / n, c = index % n
        // Arc puts each tile on a half point (84.75 → 85 at 347 pt).
        let x = (CGFloat(c) * (cw + spacing) * 2).rounded() / 2
        return CGRect(x: x, y: CGFloat(r) * (rowHeight + spacing), width: cw, height: rowHeight)
    }

    /// The slot a tile dragged over the grid would land in: the one under `point`, a gap going to
    /// the nearer side, a point past the last tile to the last slot (#176). This grid counts the
    /// open slot among its tiles.
    public func slot(at point: CGPoint) -> Int {
        guard count > 0 else { return 0 }
        let row = min(max(Int(((point.y + spacing / 2) / (rowHeight + spacing)).rounded(.down)), 0), rows - 1)
        let column = min(max(Int(((point.x + spacing / 2) / (tileWidth + spacing)).rounded(.down)), 0), columns - 1)
        return min(row * columns + column, count - 1)
    }

    /// Where the tile at `index` goes while slot `open` is held for a drop: the tiles from the
    /// open slot on move one slot along, so the grid reads as if the dragged tile were in it.
    public static func slot(ofTile index: Int, opening open: Int?) -> Int {
        guard let open, index >= open else { return index }
        return index + 1
    }
}
