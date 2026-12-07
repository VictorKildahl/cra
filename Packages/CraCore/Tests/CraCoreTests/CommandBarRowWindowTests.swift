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

