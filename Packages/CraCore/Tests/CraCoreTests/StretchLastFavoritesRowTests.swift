import CoreGraphics
import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Stretch the last row of favorites" (Discussions #1456, as in Zen; not in Arc, off by default):
/// the tiles of a short last row share the whole grid width, with the grid's gap and row height. Off, a short last row
/// keeps the tile width from the left, as Arc's does (FavoritesLayoutTests). Widths are the grid's: a 347 pt sidebar's
/// is 331. The tags link issues/1456, which GitHub sends on to the discussion, so scripts/promises.py locks them.
struct StretchLastFavoritesRowTests {
    static let stretched = TabSize(stretchLastFavoritesRow: true)

    /// Fourteen favorites four to a row end 4 + 4 + 4 + 2: the last two take half the row each.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"))
    func aShortLastRowFillsTheWidth() {
        let grid = FavoritesLayout(count: 14, width: 331, size: Self.stretched)
        let arc = FavoritesLayout(count: 14, width: 331)
        #expect(grid.columns == 4 && grid.rows == 4)
        #expect(grid.frame(at: 12) == CGRect(x: 0, y: 165, width: 161.5, height: 47))
        #expect(grid.frame(at: 13) == CGRect(x: 169.5, y: 165, width: 161.5, height: 47))
        #expect((0..<12).allSatisfy { grid.frame(at: $0) == arc.frame(at: $0) }, "the full rows stay Arc's")
        #expect(grid.gridHeight == arc.gridHeight)
    }

    /// Arc's evened-out rows, 5 → 3 + 2: the last two stretch past the third column.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"))
    func evenedOutRowsStretchTheirShortRow() {
        let grid = FavoritesLayout(count: 5, width: 331, size: Self.stretched)
        #expect(grid.columns == 3 && grid.rows == 2)
        #expect(grid.frame(at: 2).width == 105)
        #expect(grid.frame(at: 3).width == 161.5 && grid.frame(at: 4).maxX == 331)
    }

    /// A full last row is Arc's grid as it is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"))
    func aFullLastRowIsUnchanged() {
        let grid = FavoritesLayout(count: 8, width: 331, size: Self.stretched)
        let arc = FavoritesLayout(count: 8, width: 331)
        #expect((0..<8).allSatisfy { grid.frame(at: $0) == arc.frame(at: $0) })
    }

    /// Off, every grid's short last row keeps the grid's tile width from the left: Arc's, Fit more in a narrow sidebar's
    /// and Favorites per row's past four.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"),
          arguments: [TabSize.arc, TabSize(narrow: true), TabSize(favoritesPerRow: 6), TabSize(favoritesPerRow: 8)])
    func offEveryShortLastRowKeepsTheGridsTiles(size: TabSize) {
        for width in [84.0, 148, 214, 284, 331, 484] as [CGFloat] {
            for count in 1...17 {
                let grid = FavoritesLayout(count: count, width: width, size: size)
                for index in 0..<count {
                    #expect(grid.frame(at: index).width == grid.tileWidth, "\(count) at \(width)")
                    #expect(grid.frame(at: index).minX == grid.frame(at: index % grid.columns).minX, "\(count) at \(width)")
                }
            }
        }
    }

    /// The dense grid (Favorites per row past four, or Fit more in a narrow sidebar) fills its rows without evening them
    /// out, so a lone last tile spans the row, and favorites fewer than the columns share their one row.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"))
    func theDenseGridStretchesToo() {
        let six = FavoritesLayout(count: 7, width: 484, size: TabSize(favoritesPerRow: 6, stretchLastFavoritesRow: true))
        #expect(six.columns == 6)
        #expect(six.frame(at: 6) == CGRect(x: 0, y: six.rowHeight + six.spacing, width: 484, height: six.rowHeight))
        let narrow = FavoritesLayout(count: 2, width: 284, size: TabSize(narrow: true, stretchLastFavoritesRow: true))
        #expect(narrow.columns == 4 && narrow.rows == 1)
        #expect(narrow.frame(at: 0).width == 139 && narrow.frame(at: 1).minX == 145)
    }

    /// #176's drop slot follows the stretched tiles: a point over the first wide tile is its slot, not the second's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"))
    func aDropLandsOnTheStretchedTileUnderThePointer() {
        let grid = FavoritesLayout(count: 5, width: 331, size: Self.stretched)
        #expect(grid.slot(at: CGPoint(x: 120, y: 60)) == 3)
        #expect(grid.slot(at: CGPoint(x: 200, y: 60)) == 4)
        #expect(grid.slot(at: CGPoint(x: 400, y: 60)) == 4)
        #expect(FavoritesLayout(count: 5, width: 331).slot(at: CGPoint(x: 120, y: 60)) == 4, "Arc's narrower tiles")
    }

    /// Off by default; saved, read back and named in a usage report.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1456"))
    func theSettingIsOffByDefault() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!fresh.stretchLastFavoritesRow && fresh.tabSize == .arc)
        let garbled = try JSONDecoder().decode(AppSettings.self, from: Data("{\"stretchLastFavoritesRow\": \"x\"}".utf8))
        #expect(!garbled.stretchLastFavoritesRow)
        var s = AppSettings()
        s.stretchLastFavoritesRow = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.stretchLastFavoritesRow && back.tabSize.stretchLastFavoritesRow)
        #expect(UsageStats.reportedSettings.contains("stretchLastFavoritesRow"))
        #expect(UsageStats.changedSettings(s)["stretchLastFavoritesRow"] == "true")
        #expect(UsageStats.changedSettings(AppSettings())["stretchLastFavoritesRow"] == nil)
    }
}
