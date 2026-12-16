import CoreGraphics

/// Discussions #637, not in Arc: the "Compact tabs" switch Cra 0.1.60 shipped, still written to settings.json
/// (`sidebarDensity`) so an older Cra reading a newer file keeps the rows close. The Tab height slider
/// (`TabSize`) replaced the switch: `.compact` loads as its 32 pt, `.arc` as Arc's 40.
public enum SidebarDensity: String, Codable, Sendable, CaseIterable {
    case arc
    case compact

    /// The tab height this switch stood for. Yab's Compact (Prefs.swift, `Density`) takes its rows from 41 to
    /// 32 pt; Cra's 32 pt row on the same 1 pt step lands on a 33 pt pitch, 80 % of Arc's.
    public var tabHeight: Double { self == .compact ? 32 : TabSize.arcHeight }

    /// What an older Cra should draw for a tab height: anything under Arc's is its compact.
    public init(tabHeight: Double) {
        self = TabSize.clampedHeight(tabHeight) < TabSize.arcHeight ? .compact : .arc
    }

    public var rowHeight: CGFloat { TabSize(height: tabHeight).rowHeight }
    public var rowSpacing: CGFloat { TabSize(height: tabHeight).rowSpacing }
    public var rowCorner: CGFloat { TabSize(height: tabHeight).rowCorner }
    public func height(rows: Int) -> CGFloat { TabSize(height: tabHeight).height(rows: rows) }
}

/// Settings ▸ Tabs ▸ Tab height and Text size (Discussions #637 and SherpaScott on Discord, 30 Nov 2026; not in
/// Arc): how tall the sidebar's rows are and how large their titles, each a slider in whole points. Both start on
/// Arc's own (a 40 pt row 1 pt under the one above it, a 14 pt title, measured from Arc 1.168 at 2x) and go a little
/// past it, to 44 pt and 16 pt, for high-resolution screens where Arc's looked small (#1152).
///
/// Every pair fits: the largest title, 16 pt, takes about 19 pt of line and the favicon 16, so even a 28 pt row
/// keeps 4 pt of air round both. The row's corner and the favorite tiles follow the height.
///
/// Interface size (Ideas #1754; Cra's own, not in Arc) draws the whole sidebar larger or smaller. Tab height and Text
/// size keep their meaning in Arc's points, as stored, and every length here is that Arc length times the size, rounded
/// once (`InterfaceSize.scaled`): 36 pt rows at 125 % are 45 pt, where Arc's 40 are 50.
public struct TabSize: Equatable, Sendable {
    /// Arc's row and title.
    public static let arcHeight: Double = 40
    public static let arcText: Double = 14
    public static let arc = TabSize(height: arcHeight, text: arcText)
    /// What the sliders offer, in whole points: a little past Arc's at the top (#1152).
    public static let heightRange: ClosedRange<Double> = 28...44
    public static let textRange: ClosedRange<Double> = 11...16

    /// Tab height and Text size as stored, in Arc's points: what Arc's own sidebar would draw at 100 %.
    public let arcRowHeight: CGFloat
    public let arcTextSize: CGFloat
    /// Interface size (Ideas #1754; Cra's own, not in Arc): what every length below is multiplied by.
    public let interfaceSize: InterfaceSize
    /// A tab, folder or New Tab row's height, at the interface size.
    public let rowHeight: CGFloat
    /// Those rows' titles, in points, at the interface size.
    public let textSize: CGFloat
    /// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988, not in Arc, off by default): four
    /// favorites per row, pinned extensions closer together and every space's icon in the dock
    /// (`FavoritesLayout`, `PinnedExtensionGrid`, `SpaceDock`).
    public let narrow: Bool
    /// Settings ▸ Tabs ▸ Favorites per row (Discord #help, Abid, 8 Dec 2026; not in Arc): the most favorites side by
    /// side, Arc's 4 to 8 (`FavoritesLayout`).
    public let favoritesPerRow: Int
    /// Settings ▸ Tabs ▸ "Stretch the last row of favorites" (Discussions #1456, as in Zen; not in Arc, off by default):
    /// a short last row's tiles share the whole width (`FavoritesLayout`).
    public let stretchLastFavoritesRow: Bool
    /// Settings ▸ Design ▸ Sidebar ▸ Corners (Cra's own, not in Arc): the rows' and tiles' corners as a share of Arc's
    /// (`CornerRoundness`).
    public let roundness: CornerRoundness

    public init(height: Double = TabSize.arcHeight, text: Double = TabSize.arcText, narrow: Bool = false,
                favoritesPerRow: Int = FavoritesLayout.arcPerRow, stretchLastFavoritesRow: Bool = false,
                roundness: CornerRoundness = .arc, interfaceSize: InterfaceSize = .arc) {
        arcRowHeight = CGFloat(Self.clampedHeight(height))
        arcTextSize = CGFloat(Self.clampedText(text))
        self.interfaceSize = interfaceSize
        rowHeight = interfaceSize.scaled(arcRowHeight)
        textSize = interfaceSize.scaled(arcTextSize)
        self.narrow = narrow
        self.favoritesPerRow = FavoritesLayout.clampedPerRow(favoritesPerRow)
        self.stretchLastFavoritesRow = stretchLastFavoritesRow
        self.roundness = roundness
    }

    /// A stored height as the sidebar draws it: whole points within `heightRange`; anything unreadable is Arc's.
    public static func clampedHeight(_ height: Double) -> Double {
        guard height.isFinite else { return arcHeight }
        return min(heightRange.upperBound, max(heightRange.lowerBound, height.rounded()))
    }

    /// A stored text size as the sidebar draws it: whole points within `textRange`; anything unreadable is Arc's.
    public static func clampedText(_ size: Double) -> Double {
        guard size.isFinite else { return arcText }
        return min(textRange.upperBound, max(textRange.lowerBound, size.rounded()))
    }

    /// The gap between two rows: Arc's 1 pt at every height. A hairline-like gap, so it doesn't follow the interface
    /// size (scaled, 1 pt would round back to 1 at every size from 85 % to 125 % anyway).
    public var rowSpacing: CGFloat { 1 }
    /// A row's fill's corner, the same share of every height: Arc's 10 at 40, 8 at 32, 7 at 28, times the roundness.
    public var rowCorner: CGFloat { corner(arc: arcRowHeight / 4, side: rowHeight) }
    /// A tab's fill's continuous corner: Arc 1.177's 12 pt on its 36 pt fill (`CellSelectionStateView`, PR #1690), a
    /// third of the fill at every height, so 9 at 32 and 8 at 28, times the roundness: a capsule at twice Arc's.
    public var tabFillCorner: CGFloat { corner(arc: (arcRowHeight - 2 * Self.fillInset) / 3, side: rowHeight - 2 * Self.fillInset) }
    /// A favorite tile's continuous corner: Arc 1.177's 12 pt on every tile (FavoriteTileMetrics), times the roundness,
    /// never past half the tile.
    public var tileCorner: CGFloat { corner(arc: Self.arcTileCorner, side: tileHeight) }
    /// Arc 1.177's favorite tile corner.
    public static let arcTileCorner: CGFloat = 12
    /// A favorite tile's height: Arc's 47 at 40, 36 at 32 (Yab's Compact takes its pins from 45 to 34), on the
    /// line through both, so 31 at 28. Shorter, never narrower: the grid keeps Arc's columns.
    public var tileHeight: CGFloat { interfaceSize.scaled(47 - (40 - arcRowHeight) * 11 / 8) }

    /// A corner Arc draws `arc` points round, on a shape `side` points across, at the roundness and the interface size:
    /// both shares multiply Arc's corner and it is rounded once (CornerRoundness.radius).
    private func corner(arc: CGFloat, side: CGFloat) -> CGFloat { roundness.radius(arc: arc, side: side, size: interfaceSize) }

    /// How far a tab row's fill stays in from the row's top and bottom edges; developer mode's ring runs on its edge.
    /// It stays 2 pt at every interface size, as the rows' 1 pt gap does: the ring and the fill keep Arc's edge.
    public static let fillInset: CGFloat = 2

    /// Whether a tab row `rowHeight` tall has room for a second line under its title (a site in developer mode's
    /// address, GitHub #88): both lines, 1 pt apart, inside the row's fill, where developer mode's ring runs. Arc's
    /// 14 pt title just fits at 36 pt, which looks right (#1174); a shorter row drew both lines over the ring, the
    /// address across its bottom dashes, at any text size. Then the line goes and the title is centred.
    /// `titleLine` and `subtitleLine` are the two labels' line heights.
    public static func fitsSubtitle(rowHeight: CGFloat, titleLine: CGFloat, subtitleLine: CGFloat) -> Bool {
        titleLine + 1 + subtitleLine <= rowHeight - 2 * fillInset
    }

    /// Rows from the top of the list to `height` points down, for `rows` rows.
    public func height(rows: Int) -> CGFloat {
        rows <= 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowSpacing
    }
}
