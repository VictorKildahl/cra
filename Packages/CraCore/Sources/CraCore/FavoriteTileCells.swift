import CoreGraphics

/// A favorite's tile split into a cell per pane (Arc: AppItem.childItems), and the site icon in each cell, in the tile's
/// own coordinates (y down, as the tile lays out). The app draws the tile from these (FavoriteTileMetrics); the agent's
/// face keeps clear of the icons with them (MCPAgentPresence.tileFaceFrame).
public enum FavoriteTileCells {
    /// The cut between a split's cells (Arc's AppTrayItemMaskShape.lineWidth).
    public static let cut: CGFloat = 2
    /// A site's icon on a tile (Arc 1.172.1 at 1x, 9 Nov 2026, GitHub #293): 16 pt, centred in its cell with the half
    /// point dropped, so 15 pt under the top of a 47 pt tile.
    public static let icon: CGFloat = 16

    /// Cell frames along the tile, whole points, the last cell taking what rounding leaves.
    public static func frames(in bounds: CGRect, count n: Int, vertical: Bool) -> [CGRect] {
        guard n > 1 else { return [bounds] }
        let length = vertical ? bounds.height : bounds.width
        let each = (length - CGFloat(n - 1) * cut) / CGFloat(n)
        var start: CGFloat = 0
        return (0..<n).map { i in
            let end = i == n - 1 ? length : (start + each).rounded()
            defer { start = end + cut }
            return vertical ? CGRect(x: 0, y: start, width: bounds.width, height: end - start)
                            : CGRect(x: start, y: 0, width: end - start, height: bounds.height)
        }
    }

    /// The icon in each cell of a tile of `size`.
    public static func iconFrames(tile size: CGSize, count: Int, vertical: Bool) -> [CGRect] {
        frames(in: CGRect(origin: .zero, size: size), count: count, vertical: vertical).map { r in
            CGRect(x: (r.midX - icon / 2).rounded(.down), y: (r.midY - icon / 2).rounded(.down), width: icon, height: icon)
        }
    }
}
