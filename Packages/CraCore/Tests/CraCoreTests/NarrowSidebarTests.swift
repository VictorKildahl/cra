import CoreGraphics
import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988, tronic1983's patches; not in Arc, off by
/// default). From 165 to 175 pt: seven pinned extensions in one row, four square favorites per row, every space's
/// icon in the dock. Off, every grid is Arc's as measured (FavoritesLayoutTests, PinnedExtensionGridTests,
/// SpaceDockTests). Widths are the sidebar's: the grids are 16 pt narrower, the dock's room 83 pt. The tags link
/// issues/988, which GitHub sends on to the discussion, so scripts/promises.py locks them.
struct NarrowSidebarTests {
    static let narrow = TabSize(narrow: true)

    @Test(.bug("https://github.com/crabrowser/cra/issues/988"), arguments: [165, 170, 175])
    func sevenPinnedExtensionsTakeOneRow(sidebarWidth: Int) {
        let w = CGFloat(sidebarWidth - 16)
        let grid = PinnedExtensionGrid(count: 7, width: w, narrow: true)
        #expect(grid.columns == 7 && grid.rows == 1)
        #expect(grid.cellWidth >= PinnedExtensionGrid.narrowMinCellWidth)
        #expect(abs(grid.frame(at: 6).maxX - w) < 0.01, "the row spans the grid")
        #expect(grid.favoritesOffset == PinnedExtensionGrid.cellHeight + 8, "the favorites still start 8 pt under it")
        #expect(PinnedExtensionGrid.iconSize(narrow: true) == 16)
        // Arc's grid wraps them.
        let arc = PinnedExtensionGrid(count: 7, width: w)
        #expect(arc.rows == 2)
        #expect(PinnedExtensionGrid.iconSize(narrow: false) == 18)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/988"), arguments: [165, 170, 175])
    func fourSquareFavoritesPerRow(sidebarWidth: Int) {
        let w = CGFloat(sidebarWidth - 16)
        for count in [1, 3, 4, 5, 9] {
            let grid = FavoritesLayout(count: count, width: w, size: Self.narrow)
            #expect(grid.columns == 4, "\(count) favorites keep four columns")
            #expect(grid.rows == (count + 3) / 4)
            #expect(grid.rowHeight == grid.tileWidth.rounded(.down), "square tiles")
            #expect(grid.spacing == FavoritesLayout.narrowGap)
        }
        let five = FavoritesLayout(count: 5, width: w, size: Self.narrow)
        #expect(five.frame(at: 4).minX == 0 && five.frame(at: 4).minY == five.rowHeight + 6, "the fifth starts row two")
        // Arc's: two per row (three from 175 pt), 47 pt tall.
        let arc = FavoritesLayout(count: 5, width: w)
        #expect(arc.columns == (sidebarWidth < 175 ? 2 : 3) && arc.rowHeight == 47)
    }

    /// A wide sidebar keeps the Tab height's tile height: the tiles are only square while narrower than that.
    @Test(.bug("https://github.com/crabrowser/cra/issues/988"))
    func aWideSidebarsTilesKeepTheirHeight() {
        let grid = FavoritesLayout(count: 2, width: 284, size: Self.narrow)
        #expect(grid.columns == 4 && grid.rowHeight == 47)
        let short = FavoritesLayout(count: 2, width: 284, size: TabSize(height: 32, narrow: true))
        #expect(short.rowHeight == 36)
        // Under 32 pt a tile, as few columns as keep it that wide.
        #expect(FavoritesLayout(count: 4, width: 100, size: Self.narrow).columns == 2)
    }

    /// From the width where Arc's grid fits four tiles too, the space's name and the list sit where they do with the
    /// setting off: the tiles' rows are 8 pt apart, not 6 (at 290 pt, eight favorites pulled the list up 2 pt).
    @Test(arguments: [228, 260, 290, 347, 500])
    func aWideSidebarsRowsStayWhereArcsAre(sidebarWidth: Int) {
        let w = CGFloat(sidebarWidth - 16)
        for height in [28.0, 32, 40] {
            for count in 1...12 {
                let on = FavoritesLayout(count: count, width: w, size: TabSize(height: height, narrow: true))
                let off = FavoritesLayout(count: count, width: w, size: TabSize(height: height))
                #expect(on.gridHeight == off.gridHeight, "\(count) favorites, Tab height \(height)")
                #expect(on.frame(at: count - 1).minY == off.frame(at: count - 1).minY, "\(count) favorites, Tab height \(height)")
            }
        }
        // A drop in the upper half of the 8 pt between the rows still lands in the row above it.
        #expect(FavoritesLayout(count: 8, width: w, size: Self.narrow).slot(at: CGPoint(x: 1, y: 50)) == 0)
    }

    /// Taller favorite tiles, from a Tab height of 44 or a 16 pt text, have their two rows 8 pt apart at 290 pt too.
    @Test(arguments: [(TabSize(height: 44, narrow: true), 114.0), (TabSize(text: 16, narrow: true), 116.0)])
    func tallerTilesRowsStayWhereArcsAre(size: TabSize, height: Double) {
        let on = FavoritesLayout(count: 8, width: 274, size: size)
        let off = FavoritesLayout(count: 8, width: 274, size: TabSize(height: Double(size.rowHeight), text: Double(size.textSize)))
        #expect(on.rowSpacing == 8 && on.gridHeight == CGFloat(height) && off.gridHeight == CGFloat(height))
    }

    /// Ten pinned extensions take two rows of Arc's grid up to a 222 pt sidebar and one narrow row from 223 pt, so
    /// the favorites sit 36 pt higher.
    @Test func tenPinnedExtensionsGoFromTwoRowsToOne() {
        let two = PinnedExtensionGrid(count: 10, width: 206, narrow: true)
        #expect(two.rows == 2 && two.spacing == 8 && two.iconSize == 18 && two.favoritesOffset == 72)
        let one = PinnedExtensionGrid(count: 10, width: 207, narrow: true)
        #expect(one.rows == 1 && one.spacing == 3 && one.iconSize == 16 && one.favoritesOffset == 36)
    }

    /// Pinned extensions that take as few rows in Arc's grid are Arc's: 8 pt apart with 18 pt icons.
    @Test(arguments: [(260, 7), (290, 6), (290, 7), (347, 8), (500, 11)])
    func aWideSidebarsPinnedExtensionsAreArcs(sidebarWidth: Int, count: Int) {
        let w = CGFloat(sidebarWidth - 16)
        let on = PinnedExtensionGrid(count: count, width: w, narrow: true), off = PinnedExtensionGrid(count: count, width: w)
        #expect(on.height == off.height && on.iconSize == 18 && off.iconSize == 18)
        for i in 0..<count { #expect(on.frame(at: i) == off.frame(at: i)) }
    }

    /// Up to 200 pt the setting's grids keep their narrow gaps, and a wider sidebar opens them a point at a time, so
    /// dragging the sidebar's edge never makes the list jump.
    @Test func theGapsOpenWithoutAJump() {
        for sidebarWidth in 164...499 {
            let w = CGFloat(sidebarWidth - 16)
            for count in 1...12 {
                let tiles = FavoritesLayout(count: count, width: w, size: Self.narrow)
                let tilesNext = FavoritesLayout(count: count, width: w + 1, size: Self.narrow)
                let pins = PinnedExtensionGrid(count: count, width: w, narrow: true)
                let pinsNext = PinnedExtensionGrid(count: count, width: w + 1, narrow: true)
                #expect((0...CGFloat(tiles.rows)).contains(tilesNext.gridHeight - tiles.gridHeight), "\(count) at \(sidebarWidth) pt")
                if pins.rows == pinsNext.rows {
                    #expect((0...CGFloat(pins.rows)).contains(pinsNext.height - pins.height), "\(count) pins at \(sidebarWidth) pt")
                }
                if sidebarWidth <= 200 {
                    #expect(tiles.rowSpacing == FavoritesLayout.narrowGap)
                    #expect(pins.spacing == PinnedExtensionGrid.narrowGap && pins.iconSize == 16)
                }
            }
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/988"), arguments: [165, 170, 175])
    func sixSpacesShowTheirIcons(sidebarWidth: Int) {
        let room = CGFloat(sidebarWidth - 83)
        #expect(SpaceDock.isSqueezed(count: 6, room: room), "Arc's dock folds them into dots")
        #expect(!SpaceDock.isSqueezed(count: 6, room: room, narrow: true))
        let ws = SpaceDock.widths(count: 6, open: 2, room: room, narrow: true)
        #expect(Set(ws).count == 1 && ws[0] >= 13.5)
        #expect(SpaceDock.mark(for: .emoji("🏠"), isOpen: false, squeezed: false) == .emoji("🏠"))
        #expect(SpaceDock.iconSize(cellWidth: ws[0]) >= 10)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/988"))
    func tooManySpacesStillSqueeze() {
        #expect(!SpaceDock.isSqueezed(count: 8, room: 82, narrow: true), "10 pt each")
        #expect(SpaceDock.isSqueezed(count: 9, room: 82, narrow: true), "9 pt each is under the 8 pt icon's cell")
        #expect(Set(SpaceDock.widths(count: 9, open: 0, room: 82, narrow: true)).contains(SpaceDock.openCellWidth))
    }

    /// Arc's cells keep Arc's 13 pt icon; narrower ones draw it at three quarters of their width, 8 pt at least.
    @Test(.bug("https://github.com/crabrowser/cra/issues/988"))
    func iconsShrinkWithTheirCell() {
        #expect(SpaceDock.iconSize(cellWidth: 34) == 13)
        #expect(SpaceDock.iconSize(cellWidth: 22) == 13)
        #expect(SpaceDock.iconSize(cellWidth: 18) == 13)
        #expect(SpaceDock.iconSize(cellWidth: 13.5) == 10)
        #expect(SpaceDock.iconSize(cellWidth: 10) == 8)
        #expect(SpaceDock.iconSize(cellWidth: 4) == 8)
    }

    /// Off by default; on, it is saved, read back and named in a usage report.
    @Test(.bug("https://github.com/crabrowser/cra/issues/988"))
    func theSettingIsOffByDefault() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!fresh.narrowSidebar && !fresh.tabSize.narrow)
        #expect(fresh.tabSize == .arc)
        var s = AppSettings()
        s.narrowSidebar = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.narrowSidebar && back.tabSize.narrow)
        #expect(UsageStats.reportedSettings.contains("narrowSidebar"))
        #expect(UsageStats.changedSettings(s)["narrowSidebar"] == "true")
    }
}
