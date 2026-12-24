import CraCore
import Testing

/// The command bar's Actions scope (#195, Arc's typeTravel): which actions it lists and in what order.
struct ActionSearchScopeTests {
    typealias C = ActionSearchScope.Candidate<String>

    /// New Tab… and Open Command Bar would only reopen the bar; everything else is listed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/195"), arguments: [("newTab", false), ("editURL", false), ("archiveTab", true), ("toggleSidebar", true)])
    func barOpenersAreLeftOut(id: String, listed: Bool) {
        #expect(ActionSearchScope.lists(actionID: id) == listed)
    }

    /// Nothing typed: every action, the most used first, the others in menu order.
    @Test(.bug("https://github.com/crabrowser/cra/issues/195")) func nothingTypedListsByUseThenMenuOrder() {
        let actions = [
            C(id: "new-tab", score: 0, uses: 0),
            C(id: "archive", score: 0, uses: 4),
            C(id: "reload", score: 0, uses: 0),
            C(id: "sidebar", score: 9, uses: 1),
        ]
        #expect(ActionSearchScope.rank(actions, typed: false) == ["archive", "sidebar", "new-tab", "reload"])
    }

    /// Typed: actions the text doesn't name drop out, the best name leads, use breaks ties.
    @Test(.bug("https://github.com/crabrowser/cra/issues/195")) func typedRanksByMatchThenUse() {
        let actions = [
            C(id: "unrelated", score: 0, uses: 10),
            C(id: "add-top-split", score: 68, uses: 0),
            C(id: "add-split-view", score: 68, uses: 2),
            C(id: "split-prefix", score: 80, uses: 0),
        ]
        #expect(ActionSearchScope.rank(actions, typed: true) == ["split-prefix", "add-split-view", "add-top-split"])
    }

    /// Use counts are capped: a much-used action can't outrank one the text names better by far.
    @Test(.bug("https://github.com/crabrowser/cra/issues/195")) func useCannotBuryABetterName() {
        let actions = [C(id: "habit", score: 50, uses: 500), C(id: "named", score: 80, uses: 0)]
        #expect(ActionSearchScope.rank(actions, typed: true) == ["named", "habit"])
    }

    /// Close Window, Next Tab and the like are in Arc's Actions; the unscoped bar goes on leaving them out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2590"), arguments: [("closeWindow", true), ("nextTab", true), ("newWindow", true),
                                                                            ("focusPaneLeft", false), ("newTab", false)])
    func theScopeAddsArcsWindowAndTabCommands(id: String, listed: Bool) {
        #expect(ActionSearchScope.lists(actionID: id, inCommandBar: false) == listed)
    }

    /// "close" is one of Close Tab's own words, so it comes before Close Window, which only starts with it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2590")) func aWordTypedWholeComesFirst() {
        #expect(ActionSearchScope.score(80, typed: "close", words: ["close", "archive tab"]) == 81)
        #expect(ActionSearchScope.score(80, typed: "clos", words: ["close"]) == 80)
        #expect(ActionSearchScope.score(80, typed: "close", words: []) == 80)
        #expect(ActionSearchScope.score(0, typed: "close", words: ["close"]) == 0, "nothing the text doesn't name")
    }

    /// Arc's other words for a command, from its own menu file.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2590")) func arcsWordsFindACommand() {
        #expect(ActionAliases.words("clearToday").contains("close unpinned tabs"))
        #expect(ActionAliases.words("newEasel") == ["mood board"])
        #expect(ActionAliases.words("nothing") == [])
        #expect(ActionAliases.arc.values.joined().allSatisfy { $0 == $0.lowercased() && !$0.isEmpty }, "typed text is compared in lower case")
    }
}
