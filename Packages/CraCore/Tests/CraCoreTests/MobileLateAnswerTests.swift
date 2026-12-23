import CraCore
import Foundation
import Testing

/// What Cra asks iOS as it opens is asked in the background: on an iPad mini 6 it stopped at its first picture, the empty
/// home screen, and no button answered (#2479).
struct MobileLateAnswerTests {
    /// Background, main and timed work held back until the test runs it.
    private final class Queues {
        var background: [() -> Void] = []
        var main: [() -> Void] = []
        var timed: [(seconds: TimeInterval, work: () -> Void)] = []
        var asked = 0

        func answer(_ value: String) -> MobileLateAnswer<String> {
            MobileLateAnswer(until: "none", background: { self.background.append($0) }, main: { self.main.append($0) },
                             later: { self.timed.append(($0, $1)) }, ask: { self.asked += 1; return value })
        }
        func runBackground() { let run = background; background = []; run.forEach { $0() } }
        func runMain() { let run = main; main = []; run.forEach { $0() } }
        func runTimed() { let run = timed; timed = []; run.forEach { $0.work() } }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2479")) func aServiceThatNeverAnswersHoldsNothingUp() {
        let queues = Queues()
        let state = queues.answer("ready")
        var went = 0
        state.whenKnown(within: 0.5) { went += 1 }
        #expect(queues.asked == 0, "not asked on the caller's thread")
        #expect(state.value == "none")
        #expect(went == 0)
        #expect(queues.timed.map(\.seconds) == [0.5])
        queues.runTimed()
        #expect(went == 1, "it goes on without the answer")
        state.refresh()
        state.refresh()
        #expect(queues.background.count == 1, "one question at a time, however often it is asked")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2479")) func anAnswerGoesOnAtOnceAndOnlyOnce() {
        let queues = Queues()
        let state = queues.answer("ready")
        var went = 0, changes = 0
        state.changed = { changes += 1 }
        state.whenKnown(within: 0.5) { went += 1 }
        queues.runBackground()
        #expect(state.value == "none", "taken on the main thread")
        queues.runMain()
        #expect(state.value == "ready")
        #expect(state.isKnown)
        #expect(went == 1)
        #expect(changes == 1)
        queues.runTimed()
        #expect(went == 1, "the wait running out afterwards does nothing")
        state.whenKnown(within: 0.5) { went += 1 }
        #expect(went == 2, "known: no wait")
        state.refresh()
        queues.runBackground()
        queues.runMain()
        #expect(queues.asked == 2, "asked again, as Apple Intelligence can be switched on meanwhile")
        #expect(changes == 1, "the same answer changes nothing")
    }

    /// The inbox the share sheet fills is only locked when a link waits in it: the lock waits for whoever holds the
    /// file, and Cra asked for it at every launch.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2479")) func theShareInboxIsOnlyLockedForAWaitingLink() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CraInbox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!MobileShareInbox.hasLinks(in: folder), "nothing was ever shared")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        MobileShareInbox.update(in: folder) { (inbox: inout MobileShareInbox) in inbox.save(url: "https://a.invalid", title: "A", to: .phone(.tabs), at: Date()) }
        #expect(MobileShareInbox.hasLinks(in: folder))
        MobileShareInbox.update(in: folder) { (inbox: inout MobileShareInbox) in _ = inbox.take { _ in true } }
        #expect(!MobileShareInbox.hasLinks(in: folder), "taken")
    }
}
