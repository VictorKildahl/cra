import CraCore
import Foundation
import Testing

/// Arc's ⌘T keeps five rows in view and more behind them (#805, the reporter's recording of Arc):
/// ↓ past the fifth row scrolls the list one row, past the last row the selection goes back to the
/// top. Cra listed five rows and no more, so the rest of the history matching the text was out of reach.
struct CommandBarRowWindowTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/805")) func theBarHoldsMoreRowsThanItShows() {
        // Arc's fifteen (the reporter's recording), five of them in view.
        #expect(CommandBarRowWindow.maxSuggestions == 15)
        #expect(CommandBarRowWindow.visibleRows == 5)
        #expect(CommandBarRowWindow.shown(count: 10, banner: false) == 5)
        #expect(CommandBarRowWindow.shown(count: 3, banner: false) == 3)
        // The banner takes the last place in view, not a row of the list.
        #expect(CommandBarRowWindow.shown(count: 10, banner: true) == 4)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/805")) func theArrowsScrollOneRowAtATime() {
        var first = 0
        var seen: [Int] = []
        for selected in 0..<10 {
            first = CommandBarRowWindow.first(selected: selected, count: 10, shown: 5, previous: first)
            seen.append(first)
        }
        // Rows 0–4 in view while the selection is on them, then one row more per ↓.
        #expect(seen == [0, 0, 0, 0, 0, 1, 2, 3, 4, 5])
        // ↑ from the bottom: the list stays until the selection reaches its top row.
        first = CommandBarRowWindow.first(selected: 8, count: 10, shown: 5, previous: 5)
        #expect(first == 5)
        first = CommandBarRowWindow.first(selected: 4, count: 10, shown: 5, previous: 5)
        #expect(first == 4)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/805")) func aWrapBringsThatEndIntoView() {
        // ↓ on the last row selects the first: back to the top.
        #expect(CommandBarRowWindow.first(selected: 0, count: 10, shown: 5, previous: 5) == 0)
        // ↑ on the first row selects the last: the bottom five.
        #expect(CommandBarRowWindow.first(selected: 9, count: 10, shown: 5, previous: 0) == 5)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/805")) func aShorterListStaysAtTheTop() {
        #expect(CommandBarRowWindow.first(selected: 3, count: 4, shown: 5, previous: 2) == 0)
        // A new, shorter list after typing: never past its end.
        #expect(CommandBarRowWindow.first(selected: 0, count: 6, shown: 5, previous: 5) == 0)
        #expect(CommandBarRowWindow.first(selected: 5, count: 6, shown: 5, previous: 5) == 1)
    }

    /// Scrolling over the list (#1333, Arc's list scrolls with the trackpad): whole rows, stopping at both ends,
    /// and the selection stays in view, on the row under the pointer when there is one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1333"))
    func scrollingMovesTheListARowAtATime() {
        #expect(CommandBarRowWindow.scrolled(first: 0, by: 3, count: 15, shown: 5) == 3)
        #expect(CommandBarRowWindow.scrolled(first: 8, by: 4, count: 15, shown: 5) == 10, "stops with the last row at the bottom")
        #expect(CommandBarRowWindow.scrolled(first: 2, by: -5, count: 15, shown: 5) == 0, "stops at the top, no wrap")
        #expect(CommandBarRowWindow.scrolled(first: 0, by: 2, count: 5, shown: 5) == 0, "nothing beyond the rows in view")
        // The selected row left above the view: the top row takes it; below it, the bottom one.
        #expect(CommandBarRowWindow.selection(scrolledTo: 3, shown: 5, count: 15, selected: 0, pointerRow: nil) == 3)
        #expect(CommandBarRowWindow.selection(scrolledTo: 0, shown: 5, count: 15, selected: 9, pointerRow: nil) == 4)
        #expect(CommandBarRowWindow.selection(scrolledTo: 3, shown: 5, count: 15, selected: 5, pointerRow: nil) == 5)
        #expect(CommandBarRowWindow.selection(scrolledTo: 3, shown: 5, count: 15, selected: 5, pointerRow: 6) == 6)
        #expect(CommandBarRowWindow.selection(scrolledTo: 3, shown: 5, count: 15, selected: 0, pointerRow: 12) == 3,
                "a pointer off the rows in view doesn't choose")
        // Whatever the selection, the window rule keeps the list where the scroll left it.
        let first = CommandBarRowWindow.scrolled(first: 0, by: 6, count: 15, shown: 5)
        let selected = CommandBarRowWindow.selection(scrolledTo: first, shown: 5, count: 15, selected: 1, pointerRow: nil)
        #expect(CommandBarRowWindow.first(selected: selected, count: 15, shown: 5, previous: first) == first)
    }

    /// A trackpad's points add up to whole rows of the pitch, both ways; a wheel's notch is a row.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1333"))
    func wheelTurnsDeltasIntoRows() {
        var w = CommandBarRowWindow.Wheel()
        #expect(w.rows(deltaY: -20, precise: true, pitch: 50) == 0)
        #expect(w.rows(deltaY: -20, precise: true, pitch: 50) == 0)
        #expect(w.rows(deltaY: -20, precise: true, pitch: 50) == 1, "60 points down: one row, 10 kept")
        #expect(w.rows(deltaY: -140, precise: true, pitch: 50) == 3)
        #expect(w.rows(deltaY: 100, precise: true, pitch: 50) == -2, "content moving down brings the rows above")
        #expect(w.rows(deltaY: 0, precise: true, pitch: 50) == 0)
        #expect(w.rows(deltaY: -1, precise: false, pitch: 50) == 1)
        #expect(w.rows(deltaY: 0.3, precise: false, pitch: 50) == -1, "a small notch still moves a row")
        #expect(w.rows(deltaY: -3, precise: false, pitch: 50) == 3)
        #expect(w.pending == 0)
    }

    /// Two-finger scrolling follows the fingers point by point, as Arc's list does (#1333, shoeipikaia checked it in
    /// Arc): 0.1.68's main moved whole rows. It stops at both ends, a row can show cut at the top or the bottom, the
    /// selection rests only on a whole row, and a wheel's notch or the arrows line the list up on rows again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1333"))
    func trackpadScrollingFollowsTheFingers() {
        typealias O = CommandBarRowWindow.Offset
        let pitch = 50.0, height = 46.0
        #expect(O.scrolled(0, deltaY: -20, count: 15, shown: 5, pitch: pitch) == 20, "20 points down move the list 20 points")
        #expect(O.scrolled(20, deltaY: 5, count: 15, shown: 5, pitch: pitch) == 15)
        #expect(O.scrolled(10, deltaY: 40, count: 15, shown: 5, pitch: pitch) == 0, "stops at the top")
        #expect(O.scrolled(480, deltaY: -60, count: 15, shown: 5, pitch: pitch) == 500, "stops with the last row at the bottom")
        #expect(O.scrolled(0, deltaY: -60, count: 5, shown: 5, pitch: pitch) == 0, "nothing beyond the rows in view")
        // 120 points down: rows 2 and 7 cut, 3–6 whole.
        #expect(O.rowsInView(120, count: 15, shown: 5, pitch: pitch, rowHeight: height) == 2..<8)
        #expect(O.wholeRows(120, count: 15, shown: 5, pitch: pitch, rowHeight: height) == 3...6)
        #expect(O.rowsInView(100, count: 15, shown: 5, pitch: pitch, rowHeight: height) == 2..<7, "lined up: five rows")
        #expect(O.wholeRows(100, count: 15, shown: 5, pitch: pitch, rowHeight: height) == 2...6)
        #expect(O.rowsInView(0, count: 3, shown: 3, pitch: pitch, rowHeight: height) == 0..<3)
        #expect(O.row(atY: 10, offset: 120, pitch: pitch) == 2)
        #expect(O.row(atY: 40, offset: 120, pitch: pitch) == 3)
        // The selection: the row under the pointer when whole, else kept among the whole rows.
        #expect(O.selection(whole: 3...6, selected: 0, pointerRow: nil) == 3)
        #expect(O.selection(whole: 3...6, selected: 9, pointerRow: nil) == 6)
        #expect(O.selection(whole: 3...6, selected: 4, pointerRow: 5) == 5)
        #expect(O.selection(whole: 3...6, selected: 4, pointerRow: 2) == 4, "a cut row under the pointer doesn't choose")
        // A whole selected row keeps a cut list where it is; one out of view lines it up as the arrows do.
        #expect(O.keeping(selected: 4, count: 15, shown: 5, previous: 120, pitch: pitch, rowHeight: height) == 120)
        #expect(O.keeping(selected: 7, count: 15, shown: 5, previous: 120, pitch: pitch, rowHeight: height) == 150)
        #expect(O.keeping(selected: 2, count: 15, shown: 5, previous: 120, pitch: pitch, rowHeight: height) == 100)
        #expect(O.keeping(selected: 0, count: 6, shown: 5, previous: 400, pitch: pitch, rowHeight: height) == 0, "a shorter list")
        #expect(O.keeping(selected: 14, count: 15, shown: 5, previous: 0, pitch: pitch, rowHeight: height) == 500, "a wrap to the end")
        // A wheel's notch from a cut list lines up on the next row in its direction.
        #expect(O.scrolled(120, rows: 1, count: 15, shown: 5, pitch: pitch) == 150)
        #expect(O.scrolled(120, rows: -1, count: 15, shown: 5, pitch: pitch) == 100)
        #expect(O.scrolled(100, rows: 2, count: 15, shown: 5, pitch: pitch) == 200)
        #expect(O.scrolled(450, rows: 3, count: 15, shown: 5, pitch: pitch) == 500)
    }

    /// Settings ▸ Advanced ▸ Command bar (#1333, not in Arc): how many recent tabs the empty bar lists and how many
    /// results it holds once something is typed. Arc's five and fifteen by default, for settings from before too;
    /// five stay in view whatever they say.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1333"))
    func rowCountsAreSettings() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(CommandBarRowWindow.recentRows(old) == 5)
        #expect(CommandBarRowWindow.rows(old) == 15)
        var s = AppSettings()
        s.commandBarRecentRows = 15
        s.commandBarRows = 30
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(CommandBarRowWindow.recentRows(back) == 15)
        #expect(CommandBarRowWindow.rows(back) == 30)
        #expect(CommandBarRowWindow.shown(count: CommandBarRowWindow.rows(back), banner: false) == 5)
        s.commandBarRecentRows = 500
        s.commandBarRows = 2
        #expect(CommandBarRowWindow.recentRows(s) == 20, "no more than the largest choice")
        #expect(CommandBarRowWindow.rows(s) == 5, "never fewer than the rows in view")
        #expect(CommandBarRowWindow.recentRowChoices.first == 5 && CommandBarRowWindow.rowChoices.first == 15, "Arc's first")
        #expect(UsageStats.reportedSettings.isSuperset(of: ["commandBarRecentRows", "commandBarRows"]))
    }
}

