import CraCore
import Foundation
import Testing

/// Arc's "Clear unselected Today tabs": the selected tab and tabs playing sound stay.
struct TodayClearTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()

    var rows: [TodayClear.Row] {
        [.init(id: a, tabs: [a]), .init(id: b, tabs: [b]), .init(id: UUID(), tabs: [c, d]), .init(id: e, tabs: [e])]
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/406"))
    func selectedAndPlayingTabsStay() {
        #expect(TodayClear.archived(rows, selected: [e], playing: [b]) == [a, c, d])
    }

    /// A split stays whole when one of its panes is selected or playing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/406"))
    func splitStaysWhole() {
        #expect(TodayClear.archived(rows, selected: [d], playing: []) == [a, b, e])
        #expect(TodayClear.archived(rows, selected: [], playing: [c]) == [a, b, e])
    }

    @Test func nothingSelectedOrPlayingClearsAll() {
        #expect(TodayClear.archived(rows, selected: [], playing: []) == [a, b, c, d, e])
    }

    /// The Tabs menu's Clear Today asks only whether Clear would take anything (GitHub #622): the
    /// same answer as `archived`, from the first row it would take. An empty row (a folder with
    /// no tabs) takes nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/622"))
    func archivesAnyAgreesWithArchived() {
        let empty = TodayClear.Row(id: UUID(), tabs: [])
        let cases: [([TodayClear.Row], Set<UUID>, Set<UUID>)] = [
            (rows, [], []), (rows, [a, b, e], [c]), (rows, [a, b], [d, e]), (rows, [a], []),
            ([], [], []), ([empty], [], []), ([empty, .init(id: a, tabs: [a])], [a], []),
            ([empty, .init(id: a, tabs: [a])], [], []),
        ]
        for (rows, selected, playing) in cases {
            #expect(TodayClear.archivesAny(rows, selected: selected, playing: playing)
                    == !TodayClear.archived(rows, selected: selected, playing: playing).isEmpty)
        }
        #expect(!TodayClear.archivesAny(rows, selected: [a, b, c, e], playing: []), "every row keeps a tab")
        #expect(TodayClear.archivesAny(rows, selected: [a, b, c], playing: []), "the last row is idle")
    }

    /// PR #1612: once only the selected tab is left in Today, the next Clear takes it too. It stays when it plays
    /// sound, when another window shows it, when it shares its row (a split or group) or when another row is left.
    @Test func aSecondClearTakesTheLastSelectedTab() {
        let only = [TodayClear.Row(id: a, tabs: [a])]
        #expect(TodayClear.remainingSelected(only, active: a, otherSelections: [], playing: []) == a)
        #expect(TodayClear.remainingSelected(only, active: a, otherSelections: [], playing: [a]) == nil, "playing")
        #expect(TodayClear.remainingSelected(only, active: a, otherSelections: [a], playing: []) == nil, "another window's")
        #expect(TodayClear.remainingSelected(only, active: nil, otherSelections: [], playing: []) == nil, "nothing selected")
        #expect(TodayClear.remainingSelected(only, active: b, otherSelections: [], playing: []) == nil, "not in Today")
        let split = [TodayClear.Row(id: UUID(), tabs: [c, d])]
        #expect(TodayClear.remainingSelected(split, active: c, otherSelections: [], playing: []) == nil, "a split stays whole")
        let two = [TodayClear.Row(id: a, tabs: [a]), .init(id: e, tabs: [e])]
        #expect(TodayClear.remainingSelected(two, active: a, otherSelections: [e], playing: []) == nil, "another row is left")
        let withEmpty = [TodayClear.Row(id: UUID(), tabs: []), .init(id: a, tabs: [a])]
        #expect(TodayClear.remainingSelected(withEmpty, active: a, otherSelections: [], playing: []) == a,
                "an empty folder doesn't count")
    }

    /// Arc 1.176 shows ↓ Clear on the line above Today while the pointer is anywhere over the sidebar (a screen
    /// recording, 30 Nov 2026). Cra showed it only with the pointer on the line itself.
    @Test func buttonShowsWhileThePointerIsInTheSidebar() {
        let cases: [(today: Bool, sidebar: Bool, line: Bool, tidying: Bool, shown: Bool)] = [
            (true, true, false, false, true),
            (true, true, true, false, true),
            (true, false, true, false, true),
            (true, false, false, true, true),
            (true, false, false, false, false),
            (false, true, true, true, false),
            (false, true, false, false, false),
        ]
        for c in cases {
            #expect(TodayClear.buttonShown(todayHasRows: c.today, pointerInSidebar: c.sidebar, pointerOnLine: c.line, tidying: c.tidying)
                    == c.shown, "today \(c.today) sidebar \(c.sidebar) line \(c.line) tidying \(c.tidying)")
        }
    }

    /// Arc 1.176.0's Library ▸ Spaces shows ↓ Clear on every card whose Today has tabs, wherever the pointer is (a
    /// capture, 1 Dec 2026). Cra showed it on a card only while the pointer was over the Library.
    @Test func buttonShowsOnEverySpacesCardWhoseTodayHasTabs() {
        let cases: [(today: Bool, sidebar: Bool, line: Bool, shown: Bool)] = [
            (true, false, false, true),
            (true, true, false, true),
            (true, false, true, true),
            (false, false, false, false),
            (false, true, true, false),
        ]
        for c in cases {
            #expect(TodayClear.buttonShown(todayHasRows: c.today, pointerInSidebar: c.sidebar, pointerOnLine: c.line, tidying: false,
                                           onSpacesCard: true)
                    == c.shown, "a Spaces card: today \(c.today) sidebar \(c.sidebar) line \(c.line)")
        }
    }

    /// Arc 1.176.0's Library ▸ Spaces shows "↓ Clear" alone on the line of a card with many Today tabs, no Tidy (a
    /// capture, 1 Dec 2026): a card shows Clear whenever its Today has tabs, and Tidy only while it sorts, the pointer
    /// over the Library or not. In the sidebar Tidy shows with Clear.
    @Test func tidyOnASpacesCardShowsOnlyWhileItSorts() {
        let cases: [(today: Bool, sidebar: Bool, line: Bool, tidying: Bool, shown: Bool)] = [
            (true, false, false, false, false),
            (true, true, false, false, false),
            (true, false, true, false, false),
            (true, true, true, false, false),
            (true, false, false, true, true),
            (true, true, true, true, true),
            (false, true, true, true, false),
        ]
        for c in cases {
            let facts = "today \(c.today) sidebar \(c.sidebar) line \(c.line) tidying \(c.tidying)"
            #expect(TodayClear.buttonShown(todayHasRows: c.today, pointerInSidebar: c.sidebar, pointerOnLine: c.line, tidying: c.tidying,
                                           onSpacesCard: true, forTidy: true)
                    == c.shown, "Tidy on a Spaces card: \(facts)")
            #expect(TodayClear.buttonShown(todayHasRows: c.today, pointerInSidebar: c.sidebar, pointerOnLine: c.line, tidying: c.tidying,
                                           forTidy: true)
                    == TodayClear.buttonShown(todayHasRows: c.today, pointerInSidebar: c.sidebar, pointerOnLine: c.line, tidying: c.tidying),
                    "Tidy in the sidebar shows with Clear: \(facts)")
        }
    }
}
