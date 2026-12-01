import CraCore
import Testing

/// Typed "herbaty", pressed ↓ towards "herbaty czas", and the search engine's late answer listed rows without it: the
/// selection went back to the top row and "herbaty czas" was gone (30 Nov 2026).
struct CommandBarRelistTests {
    /// What the bar listed for "herbaty": the previous keystroke's suggestions, held while the new answer loads.
    static let shown = ["typed", "sugg:herbaty", "sugg:herbaty owocowe", "sugg:herbaty czas", "sugg:herbaty sklep"]
    /// The answer for "herbaty", late: no "herbaty czas", a history row, the rest in another order.
    static let fresh = ["typed", "hist:https://herbaty.pl/", "sugg:herbaty sklep", "sugg:herbaty zielone", "sugg:herbaty owocowe"]

    /// One ↓ (row 1), heading for "herbaty czas" two rows further down: the late answer changes no row and no place.
    @Test func arrowedEveryListedRowStaysWhereItIs() {
        let r = CommandBarRelist.rows(shown: Self.shown, selected: 1, fresh: Self.fresh, arrowed: true)
        #expect(r.ids == Self.shown)
        #expect(r.selected == 1)
    }

    /// ↓ then ↑ back to the top row: still arrowed for this text, still as listed.
    @Test func backOnTheTopRowTheRowsStayToo() {
        let r = CommandBarRelist.rows(shown: Self.shown, selected: 0, fresh: Self.fresh, arrowed: true)
        #expect(r.ids == Self.shown)
        #expect(r.selected == 0)
    }

    /// A row that went away while the arrows held the list leaves it; the selection follows its row.
    @Test func aRowThatWentAwayLeaves() {
        let r = CommandBarRelist.rows(shown: Self.shown, selected: 3, fresh: Self.fresh, arrowed: true) { $0 == "sugg:herbaty" }
        #expect(r.ids == ["typed", "sugg:herbaty owocowe", "sugg:herbaty czas", "sugg:herbaty sklep"])
        #expect(r.selected == 2)
    }

    /// The selected row went away: the row that moves into its place is selected; the last one when it was the last.
    @Test func theSelectedRowWentAwayTheNextOneIsSelected() {
        let next = CommandBarRelist.rows(shown: Self.shown, selected: 3, fresh: Self.fresh, arrowed: true) { $0 == "sugg:herbaty czas" }
        #expect(next.ids == ["typed", "sugg:herbaty", "sugg:herbaty owocowe", "sugg:herbaty sklep"])
        #expect(next.selected == 3)
        let last = CommandBarRelist.rows(shown: Self.shown, selected: 4, fresh: Self.fresh, arrowed: true) { $0 == "sugg:herbaty sklep" }
        #expect(last.selected == 3)
        let none = CommandBarRelist.rows(shown: ["typed"], selected: 0, fresh: Self.fresh, arrowed: true) { _ in true }
        #expect(none.ids.isEmpty && none.selected == 0)
    }

    /// "typedsite" completes to the address typed there, its history row first and what was typed below it. ↓ ↑, then
    /// that row deleted: the completion goes with it, as listing afresh gives (Greptile on #1028). Another row leaving
    /// keeps it, and a completion with no row behind it is none.
    @Test func theCompletionGoesWithTheRowThatSuppliesIt() {
        let shown = ["hist:http://typedsite.test/", "typed", "hist:http://other.test/"]
        let rows = CommandBarRelist.rows(shown: shown, selected: 0, fresh: [], arrowed: true) { $0 == shown[0] }
        #expect(rows.ids == ["typed", "hist:http://other.test/"] && rows.selected == 0)
        #expect(CommandBarRelist.completion("typedsite.test", from: shown[0], listed: rows.ids) == nil)
        let other = CommandBarRelist.rows(shown: shown, selected: 0, fresh: [], arrowed: true) { $0 == shown[2] }
        #expect(CommandBarRelist.completion("typedsite.test", from: shown[0], listed: other.ids) == "typedsite.test")
        #expect(CommandBarRelist.completion("typedsite.test", from: nil, listed: shown) == nil)
        #expect(CommandBarRelist.completion(nil, from: shown[0], listed: shown) == nil)
    }

    /// Before the arrows move: the answer is listed as it is, and a row the pointer selected keeps the selection
    /// wherever it went; one that isn't listed any more gives it to the top row.
    @Test func notArrowedTheNewAnswerListsAsItIs() {
        let top = CommandBarRelist.rows(shown: Self.shown, selected: 0, fresh: Self.fresh, arrowed: false)
        #expect(top.ids == Self.fresh && top.selected == 0)
        let hovered = CommandBarRelist.rows(shown: Self.shown, selected: 2, fresh: Self.fresh, arrowed: false)
        #expect(hovered.selected == 4)
        let gone = CommandBarRelist.rows(shown: Self.shown, selected: 3, fresh: Self.fresh, arrowed: false)
        #expect(gone.ids == Self.fresh && gone.selected == 0)
    }
}
