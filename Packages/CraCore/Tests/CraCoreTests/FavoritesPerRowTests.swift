import CoreGraphics
import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ Favorites per row (Discord #help, Abid, 8 Dec 2026; not in Arc): Arc puts four favorites side
/// by side at most, at any sidebar width and with "Fit more in a narrow sidebar" on too. Set to 5–8, as many as the
/// width fits, up to that number, on the narrow sidebar's grid. At 4, Arc's (FavoritesLayoutTests). Widths are the
/// sidebar's: the grid is 16 pt narrower.
struct FavoritesPerRowTests {
    static func size(_ n: Int, narrow: Bool = false) -> TabSize { TabSize(narrow: narrow, favoritesPerRow: n) }

    /// Abid's ask: more than four in a row. Arc's widest sidebar (500 pt) fits eight.
    @Test(arguments: [5, 6, 7, 8])
    func aWideSidebarTakesTheChosenNumber(perRow: Int) {
        let grid = FavoritesLayout(count: 12, width: 484, size: Self.size(perRow))
        #expect(grid.columns == perRow)
        #expect(grid.rows == (12 + perRow - 1) / perRow)
        #expect(grid.spacing == FavoritesLayout.narrowGap)
        #expect(grid.tileWidth >= FavoritesLayout.narrowMinTileWidth)
        #expect(abs(grid.frame(at: perRow - 1).maxX - 484) < 0.6, "the row spans the grid")
        #expect(grid.frame(at: perRow).minX == 0 && grid.frame(at: perRow).minY > 0, "the next one starts row two")
        // Arc's at the same width: four.
        #expect(FavoritesLayout(count: 12, width: 484).columns == 4)
        #expect(FavoritesLayout(count: 12, width: 484, size: TabSize(narrow: true)).columns == 4)
    }

    /// A narrower sidebar fits fewer, 32 pt tiles at least; the tiles turn square once narrower than tall.
    @Test func theWidthDecidesHowManyFit() {
        let eight = Self.size(8)
        #expect(FavoritesLayout(count: 8, width: 214, size: eight).columns == 5, "230 pt sidebar")
        #expect(FavoritesLayout(count: 8, width: 284, size: eight).columns == 7, "300 pt sidebar")
        #expect(FavoritesLayout(count: 8, width: 148, size: eight).columns == 4, "Arc's narrowest, 164 pt")
        let square = FavoritesLayout(count: 8, width: 214, size: eight)
        #expect(square.rowHeight == square.tileWidth.rounded(.down))
        let wide = FavoritesLayout(count: 8, width: 484, size: eight)
        #expect(wide.rowHeight == 47, "never taller than the Tab height's tile")
    }

    /// The rows fill up to the number: no evening out as Arc does (seven go 6 + 1, not 4 + 3), and fewer favorites
    /// than that keep their size, from the left.
    @Test func rowsFillUpToTheNumber() {
        let seven = FavoritesLayout(count: 7, width: 484, size: Self.size(6))
        #expect(seven.columns == 6 && seven.rows == 2)
        #expect(FavoritesLayout(count: 7, width: 484).columns == 4, "Arc's 4 + 3")
        let three = FavoritesLayout(count: 3, width: 484, size: Self.size(6))
        #expect(three.columns == 6 && three.rows == 1)
        #expect(three.tileWidth == seven.tileWidth)
    }

    /// At 4 the grid is Arc's, with and without the narrow sidebar's switch.
    @Test(arguments: [1, 2, 4, 5, 7, 9])
    func fourIsArcs(count: Int) {
        for width in [84.0, 124, 184, 214, 284, 331, 484] as [CGFloat] {
            #expect(FavoritesLayout(count: count, width: width, size: Self.size(4)) == FavoritesLayout(count: count, width: width))
            let narrow = FavoritesLayout(count: count, width: width, size: Self.size(4, narrow: true))
            #expect(narrow.columns == FavoritesLayout(count: count, width: width, size: TabSize(narrow: true)).columns)
        }
    }

    /// With the narrow sidebar's switch on as well, the same grid, up to the number.
    @Test func narrowSidebarTakesTheNumberToo() {
        let grid = FavoritesLayout(count: 6, width: 244, size: Self.size(6, narrow: true))
        #expect(grid.columns == 6)
        #expect(FavoritesLayout(count: 6, width: 244, size: Self.size(6)).columns == 6)
        #expect(FavoritesLayout(count: 6, width: 244, size: Self.size(4, narrow: true)).columns == 4)
    }

    /// Arc's 4 by default; saved, read back, kept within 4–8 and named in a usage report.
    @Test func theSettingIsArcsByDefault() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(fresh.favoritesPerRow == 4 && fresh.tabSize == .arc)
        var s = AppSettings()
        s.favoritesPerRow = 6
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.favoritesPerRow == 6 && back.tabSize.favoritesPerRow == 6)
        for (stored, read) in [("2", 4), ("12", 8), ("\"x\"", 4)] {
            let d = try JSONDecoder().decode(AppSettings.self, from: Data("{\"favoritesPerRow\": \(stored)}".utf8))
            #expect(d.favoritesPerRow == read)
        }
        #expect(TabSize(favoritesPerRow: 20).favoritesPerRow == 8)
        #expect(UsageStats.reportedSettings.contains("favoritesPerRow"))
        #expect(UsageStats.changedSettings(s)["favoritesPerRow"] == "6")
        #expect(UsageStats.changedSettings(AppSettings())["favoritesPerRow"] == nil)
    }
}
