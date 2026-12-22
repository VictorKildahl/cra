import CraCore
import Testing

@Suite("A tool asks to debug Cra (#2427)", .bug("https://github.com/crabrowser/cra/issues/2427"))
struct DebuggingRequestsTests {
    @Test func theFirstRequestAsksAndTheOthersWait() {
        var requests = DebuggingRequests()
        let first = requests.add(), second = requests.add()
        #expect(first.asks)
        #expect(!second.asks)
        #expect(requests.waiting == [first.id, second.id])
    }

    @Test func allowingLetsOneConnectionInAndAsksForTheNext() {
        var requests = DebuggingRequests()
        let first = requests.add().id, second = requests.add().id
        #expect(requests.answer(allow: true) == .init(allowed: first, refused: [], asksAgain: true))
        #expect(requests.answer(allow: true) == .init(allowed: second, refused: [], asksAgain: false))
        #expect(requests.waiting.isEmpty)
    }

    @Test func refusingRefusesEveryoneWaitingAndTheNextRequestAsksAgain() {
        var requests = DebuggingRequests()
        let first = requests.add().id, second = requests.add().id
        #expect(requests.answer(allow: false) == .init(allowed: nil, refused: [first, second], asksAgain: false))
        #expect(requests.add().asks)
    }

    @Test func anAnswerWithoutARequestDecidesNothing() {
        var requests = DebuggingRequests()
        #expect(requests.answer(allow: true) == .init(allowed: nil, refused: [], asksAgain: false))
    }

    /// The question's text wrapped as "chrome://" and "inspect" on two lines: a line may break after a slash.
    @Test func theAddressInTheQuestionStaysOnOneLine() {
        #expect(DebuggingRequests.message.contains("chrome:/\u{2060}/\u{2060}inspect"))
    }
}
