import CraCore
import Foundation
import Testing

struct MCPIdleReleaseTests {
    private let now = Date(timeIntervalSince1970: 100_000)
    /// `ages`: how long ago, in seconds, each agent last had an answer; its index is its name.
    private func quiet(_ ages: [TimeInterval]) -> [(id: Int, since: Date)] {
        ages.enumerated().map { ($0.offset, now.addingTimeInterval(-$0.element)) }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/459"))
    func nobodyIsAskedWhileThereIsRoom() {
        #expect(MCPIdleRelease.nearlyFull == 24)
        #expect(MCPIdleRelease.ask(open: 23, quiet: quiet([1e6, 1e6, 1e6]), now: now).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/459"))
    func aNearlyFullCraAsksTheLongestQuietAndNoMoreThanItNeeds() {
        let agents = quiet([1000, 5000, 3000, 4000])
        #expect(MCPIdleRelease.ask(open: 24, quiet: agents, now: now) == [1])
        #expect(MCPIdleRelease.ask(open: 26, quiet: agents, now: now) == [1, 3, 2])
        #expect(MCPIdleRelease.ask(open: 32, quiet: agents, now: now) == [1, 3, 2, 0])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/459"))
    func anAgentAtWorkInTheLastFifteenMinutesKeepsItsPlace() {
        #expect(MCPIdleRelease.ask(open: 32, quiet: quiet([899, 0]), now: now).isEmpty)
        #expect(MCPIdleRelease.ask(open: 32, quiet: quiet([899, 900]), now: now) == [1])
    }
}
