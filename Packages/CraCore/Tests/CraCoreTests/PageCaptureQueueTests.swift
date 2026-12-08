import CraCore
import Testing

@MainActor
struct PageCaptureQueueTests {
    /// The reporter's case: MCP's full-page capture runs, the tab's thumbnail asks for one on the same page. It waits
    /// until Chromium has answered the full-page one; started inside it, it kept that capture's emulated size as the
    /// page's own and put it back last, so the page stayed small in the corner.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1180"))
    func aSecondCaptureOfThePageWaitsForTheFirst() {
        let queue = PageCaptureQueue<Int>()
        var log: [String] = []
        var finishFull: (() -> Void)?
        queue.run(1) { done in log.append("full starts"); finishFull = done }
        queue.run(1) { done in log.append("thumbnail starts"); done() }
        #expect(log == ["full starts"])
        #expect(queue.isRunning(1))
        #expect(queue.waitingCount(1) == 1)
        finishFull?()
        #expect(log == ["full starts", "thumbnail starts"])
        #expect(!queue.isRunning(1))
        #expect(queue.waitingCount(1) == 0)
    }

    /// Captures of one page run in the order they were asked for; another page's capture doesn't wait.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1180"))
    func pagesWaitInOrderButNotForEachOther() {
        let queue = PageCaptureQueue<Int>()
        var log: [String] = []
        var finish: [String: () -> Void] = [:]
        for name in ["a1", "a2", "a3"] { queue.run(1) { done in log.append(name); finish[name] = done } }
        queue.run(2) { done in log.append("b1"); finish["b1"] = done }
        #expect(log == ["a1", "b1"])
        finish["a1"]?()
        #expect(log == ["a1", "b1", "a2"])
        finish["a2"]?()
        finish["a3"]?()
        finish["b1"]?()
        #expect(log == ["a1", "b1", "a2", "a3"])
        #expect(!queue.isRunning(1) && !queue.isRunning(2))
    }

    /// A capture that says it's done twice (Chromium's answer, then the time limit) lets only one waiting capture go.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1180"))
    func onlyTheFirstDoneCounts() {
        let queue = PageCaptureQueue<Int>()
        var log: [String] = []
        var finish: [String: () -> Void] = [:]
        for name in ["first", "second", "third"] { queue.run(7) { done in log.append(name); finish[name] = done } }
        finish["first"]?()
        finish["first"]?()
        #expect(log == ["first", "second"])
        #expect(queue.waitingCount(7) == 1)
    }
}
