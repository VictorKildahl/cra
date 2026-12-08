import CraCore
import Foundation
import Testing

/// GitHub #1311: the Mac's page translation wrote the page once, after Apple translated every text of it (41 s for a
/// heading over 165 short paragraphs, Arc under 1 s). The first translation is written at once now, the rest in parts.
struct TranslationFlushTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1311"))
    func theFirstTranslationIsWrittenAtOnce() {
        var flush = TranslationFlush(interval: 0.3)
        #expect(flush.add(0, "見出し", now: 10) == [0: "見出し"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1311"))
    func theRestIsWrittenInPartsAtMostAnIntervalApart() {
        var flush = TranslationFlush(interval: 0.3)
        _ = flush.add(0, "a", now: 10)
        #expect(flush.add(1, "b", now: 10.1) == nil)
        #expect(flush.add(2, "c", now: 10.2) == nil)
        #expect(flush.add(3, "d", now: 10.31) == [1: "b", 2: "c", 3: "d"])
        #expect(flush.add(4, "e", now: 10.4) == nil)
        #expect(flush.finish() == [4: "e"])
        #expect(flush.finish().isEmpty)
    }

    /// The partial write touches only the texts it names and marks the page translated, so Show Original restores it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1311"))
    func thePartialScriptWritesOnlyItsTexts() {
        let js = MobileTranslate.applyScript(updates: [0: "見出し", 12: "種を\"植える\""])
        #expect(js.contains(#"const out = {"0":"見出し","12":"種を\"植える\""};"#))
        #expect(js.contains("state.translated = true"))
        #expect(MobileTranslate.applyScript(updates: [:]).contains("const out = {};"))
    }
}
