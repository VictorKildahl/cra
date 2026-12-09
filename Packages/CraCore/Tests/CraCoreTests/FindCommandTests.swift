import CraCore
import Foundation
import JavaScriptCore
import Testing

struct FindCommandTests {
    /// GitHub #577: ⌘F in a Little Window did nothing; it dropped Edit ▸ Find's commands. Each of
    /// them is a command its own find bar answers.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/577"))
    func findCommandsAreTheBarsToAnswer() {
        #expect(FindCommand(action: "find") == .show)
        #expect(FindCommand(action: "findNext") == .step(forward: true))
        #expect(FindCommand(action: "findPrevious") == .step(forward: false))
        #expect(FindCommand(action: "useSelectionForFind") == .useSelection)
        #expect(FindCommand(action: "find")?.effect(barShown: false) == .showBar)
        #expect(FindCommand(action: "find")?.effect(barShown: true) == .showBar)
    }

    @Test func otherActionsAreNotFindCommands() {
        for id in ["jumpToSelection", "findInSidebar", "newTab", "", "Find"] { #expect(FindCommand(action: id) == nil) }
    }

    /// ⌘G and ⇧⌘G search again while the bar is up; with it closed they open it.
    @Test func nextAndPreviousOpenAClosedBar() {
        #expect(FindCommand.step(forward: true).effect(barShown: true) == .search(forward: true))
        #expect(FindCommand.step(forward: false).effect(barShown: true) == .search(forward: false))
        #expect(FindCommand.step(forward: true).effect(barShown: false) == .showBar)
        #expect(FindCommand.step(forward: false).effect(barShown: false) == .showBar)
        #expect(FindCommand.useSelection.effect(barShown: false) == .searchSelection)
        #expect(FindCommand.useSelection.effect(barShown: true) == .searchSelection)
    }
}

struct FindSelectionTests {
    /// Victor 9 Dec: a word double-clicked on a page, then ⌘F, opens the bar searching that word, as
    /// Chrome's does. Unless the bar's field has the keys: then ⌘F selects what's typed there.
    @Test func findWithThePageFocusedSearchesItsSelection() {
        #expect(FindCommand.show.showsBarWithSelection(barHasKeys: false))
        #expect(!FindCommand.show.showsBarWithSelection(barHasKeys: true))
        // Only ⌘F: ⌘G and ⇧⌘G opening a closed bar keep the last search; ⌘E has its own effect.
        for command in [FindCommand.step(forward: true), .step(forward: false), .useSelection] {
            #expect(!command.showsBarWithSelection(barHasKeys: false))
        }
    }

    @Test func aSelectedWordIsTheSearch() {
        #expect(FindCommand.query(fromSelection: "Arc") == "Arc")
        #expect(FindCommand.query(fromSelection: "  spaces kept inside  ") == "spaces kept inside")
        #expect(FindCommand.query(fromSelection: "<b>&amp; literal.") == "<b>&amp; literal.")
    }

    /// A selection over several lines gives its first, as Chrome cuts text for its one-line field.
    @Test func aSelectionOverSeveralLinesGivesItsFirst() {
        #expect(FindCommand.query(fromSelection: "first line\nsecond line") == "first line")
        #expect(FindCommand.query(fromSelection: "\r\n\n  heading  \r\nbody") == "heading")
        #expect(FindCommand.query(fromSelection: "tab\tinside\u{2028}next") == "tab\tinside")
    }

    /// No selection (a click that selected nothing, only spaces) leaves the last search in the bar.
    @Test func noSelectionLeavesTheLastSearch() {
        for empty in ["", " ", "\n", " \t\r\n "] { #expect(FindCommand.query(fromSelection: empty) == nil) }
    }

    /// A paragraph selected stays out of the bar, as in Chrome (250 characters at most).
    @Test func aLongSelectionLeavesTheLastSearch() {
        let longest = String(repeating: "a", count: FindCommand.maximumSelectionLength)
        #expect(FindCommand.query(fromSelection: "  " + longest + "\n") == longest)
        #expect(FindCommand.query(fromSelection: longest + "b") == nil)
        #expect(FindCommand.query(fromSelection: "short line\n" + longest) == nil)
    }

    /// The page script returns the selection and collapses it to its start exactly when ⌘F will
    /// search it, so the page's find makes the selected word the active match, not the next one.
    @Test func thePageScriptCollapsesOnlyASelectionItSearches() throws {
        let longest = String(repeating: "a", count: FindCommand.maximumSelectionLength)
        for selected in ["Prefilled", "  two words \n", "first\nsecond", "", " \n\t", longest, longest + "b", "it's \"quoted\""] {
            let js = try #require(JSContext())
            js.setObject(selected, forKeyedSubscript: "selected" as NSString)
            js.evaluateScript("""
                var collapsed = false;
                var getSelection = () => ({ rangeCount: 1, toString: () => selected, collapseToStart: () => { collapsed = true } });
                """)
            let params = try #require(JSONSerialization.jsonObject(with: Data(FindCommand.selectionParams.utf8)) as? [String: Any])
            #expect(params["returnByValue"] as? Bool == true)
            let result = js.evaluateScript(try #require(params["expression"] as? String))
            #expect(js.exception == nil, "\(String(describing: js.exception))")
            #expect(result?.toString() == selected)
            let searched = FindCommand.query(fromSelection: selected) != nil
            #expect(js.objectForKeyedSubscript("collapsed").toBool() == searched, "selection \(selected.debugDescription)")
        }
        let none = try #require(JSContext())
        none.evaluateScript("var getSelection = () => null;")
        #expect(none.evaluateScript(FindCommand.selectionScript)?.toString() == "")
    }

    /// A busy page can't keep ⌘F from opening the bar for long.
    @Test func theWaitForTheSelectionIsShort() {
        #expect(FindCommand.selectionWait > 0 && FindCommand.selectionWait <= 0.3)
    }
}
