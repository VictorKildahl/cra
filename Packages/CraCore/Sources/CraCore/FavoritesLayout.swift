import CoreGraphics

/// Where a space's favorite tiles go in a grid `width` points wide (the sidebar less 8 pt each side).
///
/// Arc 1.171 (AX frames, 1–9 favorites at sidebar widths 100–347, 31 Oct): at most as many
/// columns (up to four) as keep a tile at least as wide as it is tall (47 pt), then the fewest
/// that need no more rows: one favorite fills the row, five go 3 + 2, nine 3 × 3, four at
/// 200 pt 2 × 2 (#29). A short last row keeps the tile width, from the left.
public struct FavoritesLayout: Equatable {
    public static let tileHeight: CGFloat = 47
    public static let gap: CGFloat = 8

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

    /// A tile's height: Arc's 47 at Arc's tab height, 36 at 32 (`TabSize.tileHeight`).
    public var rowHeight: CGFloat { size.tileHeight }

    public var columns: Int {
        let widest = (1...4).last { (width - CGFloat($0 - 1) * Self.gap) / CGFloat($0) >= Self.tileHeight } ?? 1
        guard count > 0 else { return widest }
        let rows = (count + widest - 1) / widest
        return (count + rows - 1) / rows
    }

    public var rows: Int { (count + columns - 1) / columns }

    public var tileWidth: CGFloat { (width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns) }

    /// The tiles' height, 0 with no favorites.
    public var gridHeight: CGFloat {
        rows == 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * Self.gap
    }

    public func frame(at index: Int) -> CGRect {
        let n = columns, cw = tileWidth
        let r = index / n, c = index % n
        // Arc puts each tile on a half point (84.75 → 85 at 347 pt).
        let x = (CGFloat(c) * (cw + Self.gap) * 2).rounded() / 2
        return CGRect(x: x, y: CGFloat(r) * (rowHeight + Self.gap), width: cw, height: rowHeight)
    }

    /// The slot a tile dragged over the grid would land in: the one under `point`, a gap going to
    /// the nearer side, a point past the last tile to the last slot (#176). This grid counts the
    /// open slot among its tiles.
    public func slot(at point: CGPoint) -> Int {
        guard count > 0 else { return 0 }
        let row = min(max(Int(((point.y + Self.gap / 2) / (rowHeight + Self.gap)).rounded(.down)), 0), rows - 1)
        let column = min(max(Int(((point.x + Self.gap / 2) / (tileWidth + Self.gap)).rounded(.down)), 0), columns - 1)
        return min(row * columns + column, count - 1)
    }

    /// Where the tile at `index` goes while slot `open` is held for a drop: the tiles from the
    /// open slot on move one slot along, so the grid reads as if the dragged tile were in it.
    public static func slot(ofTile index: Int, opening open: Int?) -> Int {
        guard let open, index >= open else { return index }
        return index + 1
    }
}
