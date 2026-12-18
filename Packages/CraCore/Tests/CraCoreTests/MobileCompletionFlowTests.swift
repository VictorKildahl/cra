import CraCore
import Testing

/// The engine's completions under the iPhone search field while the user types (GitHub #1940): they emptied on every
/// keystroke until the engine answered, and each answer shuffled the rows, so the list flickered.
struct MobileCompletionFlowTests {
    let key = { (q: String) in "https://engine.example/suggest?q=\(q)" }

    /// Until the engine answers, the completions shown that still start with the text stay; the others go.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1940"))
    func aKeystrokeKeepsTheCompletionsThatStillFit() {
        var flow = MobileCompletionFlow()
        _ = flow.typed("how are gui", key: key("how are gui"))
        _ = flow.answered(["how are guinea pigs as pets", "how are guitar strings numbered", "How are guinea pigs put to sleep"],
                          typed: "how are gui", key: key("how are gui"))
        let next = flow.typed("how are guin", key: key("how are guin"))
        #expect(next.shown == ["how are guinea pigs as pets", "How are guinea pigs put to sleep"])
        #expect(next.ask)
    }

    /// An answer keeps a completion already shown in its row; the new ones fill the rows left, in the engine's order.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1940"))
    func anAnswerKeepsShownCompletionsInTheirRows() {
        var flow = MobileCompletionFlow()
        _ = flow.typed("pigs r", key: key("pigs r"))
        _ = flow.answered(["pigs r", "pigs rodents", "pigs related to capybaras", "pigs put to sleep"], typed: "pigs r", key: key("pigs r"))
        _ = flow.typed("pigs re", key: key("pigs re"))
        // Shown while waiting: capybaras, the one left that starts with "pigs re". The engine now ranks rats first.
        let shown = flow.answered(["pigs re", "pigs related to rats", "pigs related to capybaras", "pigs as pets"],
                                  typed: "pigs re", key: key("pigs re"))
        // The engine's own row for the typed text is the sheet's typed row, so it takes no place here.
        #expect(shown == ["pigs related to capybaras", "pigs related to rats", "pigs as pets"])
    }

    /// Text typed before (a backspace, or typing it again) shows its answer at once, without asking the engine again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1940"))
    func textTypedBeforeIsAnsweredWithoutAsking() {
        var flow = MobileCompletionFlow()
        _ = flow.typed("pi", key: key("pi"))
        _ = flow.answered(["pi", "pizza", "pigs"], typed: "pi", key: key("pi"))
        _ = flow.typed("pif", key: key("pif"))
        _ = flow.answered(["pif", "pifs"], typed: "pif", key: key("pif"))
        let back = flow.typed("pi", key: key("pi"))
        #expect(!back.ask)
        #expect(Set(back.shown) == ["pizza", "pigs"])
    }

    /// Nothing typed, or nowhere to ask: nothing shown and nothing asked.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1940"))
    func emptyTextShowsNothing() {
        var flow = MobileCompletionFlow()
        _ = flow.typed("a", key: key("a"))
        _ = flow.answered(["apple"], typed: "a", key: key("a"))
        let empty = flow.typed("  ", key: nil)
        #expect(empty.shown.isEmpty)
        #expect(!empty.ask)
    }

    /// The cache holds the last answers only.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1940"))
    func theCacheKeepsTheNewestAnswers() {
        var flow = MobileCompletionFlow()
        for n in 0...MobileCompletionFlow.cacheSize {
            _ = flow.typed("q\(n)", key: key("q\(n)"))
            _ = flow.answered(["q\(n) x"], typed: "q\(n)", key: key("q\(n)"))
        }
        #expect(flow.typed("q0", key: key("q0")).ask, "the oldest answer was dropped")
        #expect(!flow.typed("q\(MobileCompletionFlow.cacheSize)", key: key("q\(MobileCompletionFlow.cacheSize)")).ask)
    }
}
