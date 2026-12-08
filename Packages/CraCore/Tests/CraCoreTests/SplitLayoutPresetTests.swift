import CoreGraphics
import CraCore
import Foundation
import Testing

/// The layout pictures at the top of a split pane's menu with Links ▸ "Stack panes in a split" on (not in
/// Arc): Victor, 8 Dec 2026, "show some kind of layouts to choose from when clicking that button", and one
/// page the full height on the left with the others stacked on the right.
struct SplitLayoutPresetTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()

    /// Two panes go side by side or stacked; three add one big pane on either side or end; four add the grid.
    @Test func presetsPerPaneCount() {
        #expect(SplitLayoutPreset.presets(panes: 1) == [])
        #expect(SplitLayoutPreset.presets(panes: 2) == [.columns, .rows])
        #expect(SplitLayoutPreset.presets(panes: 3) == [.columns, .mainLeft, .mainRight, .rows, .mainTop, .mainBottom])
        #expect(SplitLayoutPreset.presets(panes: 4) == [.columns, .mainLeft, .mainRight, .grid, .rows, .mainTop, .mainBottom])
    }

    /// The pane whose menu it is becomes the big one: full height on the left, the others stacked on the
    /// right in their order, half the width each side.
    @Test func mainLeftPutsTheMenusPaneFirst() {
        let s = SplitLayoutPreset.mainLeft.stacks([a, b, c], main: b)
        #expect(s.lines == [[b], [a, c]])
        #expect(s.lineFactors == [0.5, 0.5])
        let r = SplitLayoutPreset.mainRight.stacks([a, b, c], main: a)
        #expect(r.lines == [[b, c], [a]])
        // Laid out: the left page the window's height, the two on the right half of it each.
        let layout = SplitStackLayout(ids: s.order, stacks: s, orientation: .horizontal, containerSize: CGSize(width: 1200, height: 800)).compute()
        #expect(layout.frames[b] == CGRect(x: 0, y: 0, width: 595, height: 800))
        #expect(layout.frames[a]?.height == 395 && layout.frames[c]?.height == 395 && layout.frames[a]?.minX == 605)
    }

    /// Without a main pane, or one not in the split, the first pane is the big one.
    @Test func mainFallsBackToTheFirstPane() {
        #expect(SplitLayoutPreset.mainTop.stacks([a, b, c]).lines == [[a], [b, c]])
        #expect(SplitLayoutPreset.mainBottom.stacks([a, b, c], main: UUID()).lines == [[a, b], [c]])
    }

    /// Columns and rows are lines of one: Arc's row or column, with nothing stacked.
    @Test func columnsAndRowsAreNotStacked() {
        #expect(SplitLayoutPreset.columns.stacks([a, b, c]).isStacked == false)
        #expect(SplitLayoutPreset.rows.stacks([a, b, c]).lines == [[a], [b], [c]])
        #expect(SplitLayoutPreset.rows.orientation == .vertical && SplitLayoutPreset.columns.orientation == .horizontal)
    }

    /// The grid is as square as it goes.
    @Test func gridShapes() {
        #expect(SplitLayoutPreset.grid.lineCounts(panes: 4) == [2, 2])
        #expect(SplitLayoutPreset.grid.lineCounts(panes: 5) == [2, 2, 1])
        #expect(SplitLayoutPreset.grid.lineCounts(panes: 6) == [2, 2, 2])
        #expect(SplitLayoutPreset.grid.lineCounts(panes: 8) == [3, 3, 2])
        #expect(SplitLayoutPreset.grid.stacks([a, b, c, d]).lines == [[a, b], [c, d]])
    }

    /// The menu marks the layout the split shows: a stack dragged into the same shape counts, one shaped
    /// otherwise marks none, and with the switch off only Arc's two are shown.
    @Test func currentLayout() {
        let ids = [a, b, c]
        #expect(SplitLayoutPreset.current(ids: ids, orientation: .horizontal, stacks: nil) == .columns)
        #expect(SplitLayoutPreset.current(ids: ids, orientation: .vertical, stacks: SplitStacks(lines: [[a], [b], [c]])) == .rows)
        #expect(SplitLayoutPreset.current(ids: ids, orientation: .horizontal, stacks: SplitStacks(lines: [[a], [b, c]])) == .mainLeft)
        #expect(SplitLayoutPreset.current(ids: ids, orientation: .horizontal, stacks: SplitStacks(lines: [[a, b], [c]])) == .mainRight)
        #expect(SplitLayoutPreset.current(ids: ids, orientation: .vertical, stacks: SplitStacks(lines: [[a], [b, c]])) == .mainTop)
        #expect(SplitLayoutPreset.current(ids: ids, orientation: .horizontal, stacks: SplitStacks(lines: [[a], [b, c]]), stacked: false) == .columns)
        let four = [a, b, c, d]
        #expect(SplitLayoutPreset.current(ids: four, orientation: .horizontal, stacks: SplitStacks(lines: [[a, b], [c, d]])) == .grid)
        #expect(SplitLayoutPreset.current(ids: [a, b, c, d, e], orientation: .horizontal, stacks: SplitStacks(lines: [[a, b, c], [d], [e]])) == nil)
    }

    /// The menu's rows name the layouts with the others counted (design 2 of five Victor picked, 8 Dec).
    @Test func rowNames() {
        #expect(SplitLayoutPreset.presets(panes: 3).map { $0.title(panes: 3) } ==
                ["Side by Side", "One Left, Two Stacked", "Two Stacked, One Right", "Stacked", "One on Top, Two Below", "Two on Top, One Below"])
        #expect(SplitLayoutPreset.mainLeft.title(panes: 4) == "One Left, Three Stacked")
        #expect(SplitLayoutPreset.grid.title(panes: 4) == "Grid")
    }

    /// The drop region says where the page goes, as the split Joyce sent does.
    @Test func dropLabels() {
        typealias P = SplitDropProposal
        #expect(P.label(for: .stack(.init(index: 1, after: true)), panes: 2, orientation: .horizontal) == "Add Bottom Split")
        #expect(P.label(for: .stack(.init(index: 0, after: false)), panes: 2, orientation: .horizontal) == "Add Top Split")
        #expect(P.label(for: .stack(.init(index: 0, after: true)), panes: 2, orientation: .vertical) == "Add Right Split")
        #expect(P.label(for: .insert(.init(index: 2, orientation: .horizontal)), panes: 2, orientation: .horizontal) == "Add Right Split")
        #expect(P.label(for: .insert(.init(index: 0, orientation: .horizontal)), panes: 2, orientation: .horizontal) == "Add Left Split")
        #expect(P.label(for: .insert(.init(index: 1, orientation: .horizontal)), panes: 2, orientation: .horizontal) == "Add Split Here")
        #expect(P.label(for: .insert(.init(index: 1, orientation: .vertical)), panes: 1, orientation: .horizontal) == "Add Bottom Split")
        #expect(P.label(for: .replace(index: 0), panes: 2, orientation: .horizontal) == "Replace Tab")
    }
}
