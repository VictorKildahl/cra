import CraCore
import Testing

/// WebKit's decision handlers must be called before they go (crash-webkit-camera-request-dropped):
/// a WebKit page's camera request whose tab closed under Cra's card was let go of unanswered, and
/// WebKit stopped Cra. AnswerOnce answers once, and gives its fallback when dropped unanswered.
struct AnswerOnceTests {
    @Test(.bug(id: "crash-webkit-camera-request-dropped"))
    func aDroppedAnswerGivesItsFallbackOnce() {
        var answers: [Bool] = []
        var drops = 0
        do {
            let once = AnswerOnce(fallback: false, dropped: { drops += 1 }) { answers.append($0) }
            #expect(!once.isAnswered)
            _ = once
        }
        #expect(answers == [false], "let go of unanswered, it answers its fallback")
        #expect(drops == 1, "and says it was dropped")
    }

    @Test(.bug(id: "crash-webkit-camera-request-dropped"))
    func anAnswerIsGivenOnlyOnce() {
        var answers: [Bool] = []
        var drops = 0
        do {
            let once = AnswerOnce(fallback: false, dropped: { drops += 1 }) { answers.append($0) }
            once(true)
            #expect(once.isAnswered)
            once(false)
        }
        #expect(answers == [true], "the first call answers; a later call and the release add nothing")
        #expect(drops == 0, "an answered request was not dropped")
    }

    /// The way Cra's permission requests hold it: inside the completion a delegate may drop.
    @Test(.bug(id: "crash-webkit-camera-request-dropped"))
    func aCompletionDroppedWithItsRequestAnswers() {
        var answers: [String] = []
        var completion: ((Bool) -> Void)? = {
            let once = AnswerOnce(fallback: "deny") { answers.append($0) }
            return { allowed in once(allowed ? "grant" : "deny") }
        }()
        #expect(completion != nil && answers.isEmpty, "nothing answers while the request waits")
        completion = nil
        #expect(answers == ["deny"], "the dropped request answers no")
    }
}
