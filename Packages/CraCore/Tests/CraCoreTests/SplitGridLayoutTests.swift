import CoreGraphics
import CraCore
import Foundation
import Testing

/// Links ▸ Split View ▸ "Show four panes as a grid" (Discussion #1050, not in Arc): four or more panes in
/// a grid, two by two for four, each axis with Arc's 10 pt gap and 220 pt minimum.
struct SplitGridLayoutTests {
    let ids = (0..<8).map { _ in UUID() }
    let area = CGSize(width: 1200, height: 800)

    /// "x,y,wxh" per pane, y from the top, in pane order.
    func frames(_ n: Int, _ orientation: SplitOrientation = .horizontal, factors: SplitGridFactors = .init(),
                size: CGSize? = nil) -> [String] {
        let size = size ?? area
        let result = SplitGridLayout(ids: Array(ids.prefix(n)), orientation: orientation, containerSize: size, factors: factors).compute()
        return ids.prefix(n).map { id in
            let f = result.frames[id]!
            return "\(Int(f.minX)),\(Int(size.height - f.maxY)),\(Int(f.width))x\(Int(f.height))"
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func onlyWithTheSettingAndFourPanes() {
        #expect(!SplitGridLayout.applies(panes: 4, enabled: false), "off by default: Arc's one row")
        #expect(!SplitGridLayout.applies(panes: 3, enabled: true), "three stay in a row")
        #expect(SplitGridLayout.applies(panes: 4, enabled: true))
        #expect(SplitGridLayout.applies(panes: 8, enabled: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func shapesFillRowsOfTheSquareRoot() {
        #expect(SplitGridLayout.shape(panes: 4) == (2, 2))
        #expect(SplitGridLayout.shape(panes: 5) == (2, 3))
        #expect(SplitGridLayout.shape(panes: 6) == (2, 3))
        #expect(SplitGridLayout.shape(panes: 7) == (3, 3))
        #expect(SplitGridLayout.shape(panes: 8) == (3, 3))
        #expect(SplitGridLayout.size(panes: 6, orientation: .horizontal) == (3, 2))
        #expect(SplitGridLayout.size(panes: 6, orientation: .vertical) == (2, 3))
    }

    /// Four panes are quadrants, in reading order; stacked, they go down the first column first.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func fourPanesTwoByTwo() {
        #expect(frames(4) == ["0,0,595x395", "605,0,595x395", "0,405,595x395", "605,405,595x395"])
        #expect(frames(4, .vertical) == ["0,0,595x395", "0,405,595x395", "605,0,595x395", "605,405,595x395"])
    }

    /// Five panes: three on top, and the last pane takes what the bottom row leaves.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func theLastPaneFillsItsRow() {
        #expect(frames(5, size: CGSize(width: 1220, height: 800))
            == ["0,0,400x395", "410,0,400x395", "820,0,400x395", "0,405,400x395", "410,405,810x395"])
        #expect(frames(5, .vertical, size: CGSize(width: 1200, height: 1220))
            == ["0,0,595x400", "0,410,595x400", "0,820,595x400", "605,0,595x400", "605,410,595x810"])
    }

    /// The row divider crosses the whole area, the column dividers only the rows with panes on both sides.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func dividersSpanTheRowsTheyDivide() {
        let four = SplitGridLayout(ids: Array(ids.prefix(4)), orientation: .horizontal, containerSize: area).compute()
        #expect(four.dividers == [.init(axis: .vertical, index: 0), .init(axis: .horizontal, index: 0)])
        #expect(four.gaps == [CGRect(x: 0, y: 395, width: 1200, height: 10), CGRect(x: 595, y: 0, width: 10, height: 800)])

        let five = SplitGridLayout(ids: Array(ids.prefix(5)), orientation: .horizontal, containerSize: CGSize(width: 1220, height: 800)).compute()
        #expect(five.dividers.map(\.axis) == [.vertical, .horizontal, .horizontal])
        // Between columns 1 and 2 both rows have a pane on each side; between 2 and 3 only the top row.
        #expect(five.gaps[1] == CGRect(x: 400, y: 0, width: 10, height: 800))
        #expect(five.gaps[2] == CGRect(x: 810, y: 405, width: 10, height: 395))
    }

    /// A divider drag moves one axis with Arc's minimum and keeps the other's sizes.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func dragsMoveOneAxisAndKeepTheMinimum() {
        let layout = SplitGridLayout(ids: Array(ids.prefix(4)), orientation: .horizontal, containerSize: area,
                                     factors: .init(columns: [], rows: [0.6, 0.4]))
        let wider = layout.dragging(.init(axis: .horizontal, index: 0), by: 119)
        #expect(wider.rows == [0.6, 0.4])
        #expect(wider.columns.map { ($0 * 100).rounded() } == [60, 40])
        #expect(frames(4, factors: wider)[0] == "0,0,714x474")
        // Past the other pane's minimum, it stops there.
        let far = layout.dragging(.init(axis: .horizontal, index: 0), by: 5000)
        #expect(frames(4, factors: far)[1] == "980,0,220x474")
        // The row divider dragged down 100 pt stops at the bottom row's 220 pt.
        let rows = SplitGridLayout(ids: Array(ids.prefix(4)), orientation: .horizontal, containerSize: area,
                                   factors: wider).dragging(.init(axis: .vertical, index: 0), by: 100)
        #expect(rows.columns == wider.columns)
        #expect(frames(4, factors: rows)[2] == "0,580,714x220")
    }

    /// A double-click on a divider evens the two columns or rows beside it; the third column and the other axis stay.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aDividersDoubleClickEvensOnlyItsTwoColumnsOrRows() {
        let size = CGSize(width: 1220, height: 810)
        let layout = SplitGridLayout(ids: Array(ids.prefix(6)), orientation: .horizontal, containerSize: size,
                                     factors: .init(columns: [0.2, 0.5, 0.3], rows: [0.6, 0.4]))
        #expect(frames(6, factors: layout.dragging(.init(axis: .horizontal, index: 0), by: nil), size: size)
            == ["0,0,420x480", "430,0,420x480", "860,0,360x480", "0,490,420x320", "430,490,420x320", "860,490,360x320"])
        #expect(frames(6, factors: layout.dragging(.init(axis: .vertical, index: 0), by: nil), size: size)
            == ["0,0,240x400", "250,0,600x400", "860,0,360x400", "0,410,240x400", "250,410,600x400", "860,410,360x400"])
    }

    /// Sizes that don't fit the grid (panes added, the split flipped) count as equal ones.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func sizesForAnotherShapeAreEqual() {
        let stale = SplitGridFactors(columns: [0.2, 0.3, 0.5], rows: [0.7, 0.3])
        #expect(frames(4, factors: stale) == ["0,0,595x553", "605,0,595x553", "0,563,595x237", "605,563,595x237"])
        #expect(frames(4, factors: .init(columns: [0, 0], rows: [.nan, 1])) == frames(4))
    }

    /// A page in full screen takes the area and hides the others, as in a row (#1111).
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func fullScreenPaneTakesTheArea() {
        var layout = SplitGridLayout(ids: Array(ids.prefix(4)), orientation: .horizontal, containerSize: area)
        layout.fullscreenPane = ids[3]
        let r = layout.compute()
        #expect(r.frames[ids[3]] == CGRect(origin: .zero, size: area))
        #expect(r.hidden == Set(ids.prefix(3)))
        #expect(r.gaps.isEmpty && r.dividers.isEmpty)
    }

    /// One row or column names each divider with the split's orientation, as the shell's handles need.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func aRowsDividersHaveItsOrientation() {
        let row = SplitPaneLayout(panes: ids.prefix(3).map { .init(id: $0, factor: 1) }, orientation: .vertical, containerSize: area).compute()
        #expect(row.dividers == [.init(axis: .vertical, index: 0), .init(axis: .vertical, index: 1)])
    }

    /// Off unless turned on; a grid's sizes are kept with the split, and a split saved before (or by an
    /// older Cra) has none. A broken `grid` value doesn't lose the split.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1050"))
    func settingAndSizesAreSaved() throws {
        let decoder = ModelFixtureTests.decoder, encoder = ModelFixtureTests.encoder
        #expect(!AppSettings().splitGrid)
        #expect(try !decoder.decode(AppSettings.self, from: Data("{}".utf8)).splitGrid)
        var on = AppSettings()
        on.splitGrid = true
        #expect(try decoder.decode(AppSettings.self, from: encoder.encode(on)).splitGrid)
        #expect(UsageStats.reportedSettings.contains("splitGrid"))

        #expect(try decoder.decode(SplitData.self, from: Data("{}".utf8)).grid == nil)
        #expect(!String(decoding: try encoder.encode(SplitData()), as: UTF8.self).contains("grid"), "nothing new in a split without one")
        var split = SplitData()
        split.grid = SplitGridFactors(columns: [0.6, 0.4], rows: [0.5, 0.5])
        #expect(try decoder.decode(SplitData.self, from: encoder.encode(split)).grid == split.grid)
        let broken = try decoder.decode(SplitData.self, from: Data(#"{"orientation": "vertical", "grid": 3}"#.utf8))
        #expect(broken.grid == nil && broken.orientation == .vertical)
    }
}
