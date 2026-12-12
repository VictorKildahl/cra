import CraCore
import Testing

struct MCPSnapshotTests {
    @Test func exactLimitsFitUntilAnotherElementMatches() {
        for size in [50, 200] { // 600 × 200 reaches both limits at once.
            var budget = MCPSnapshotBudget()
            let accepted = (0..<600).filter { _ in budget.accept(rowBytes: size) }
            #expect(accepted.count == 600)
            #expect(budget.cutoff == nil && budget.hint == nil)
            let extra = budget.accept(rowBytes: size)
            #expect(!extra && budget.cutoff == .elements)
            #expect(budget.hint?.hasPrefix("Cut off at 600 elements.") == true)
        }
    }

    @Test func byteLimitCountsOnlyAcceptedRows() {
        var budget = MCPSnapshotBudget()
        let accepted = (0..<300).filter { _ in budget.accept(rowBytes: 542) }
        #expect(accepted.count == 221)
        #expect(budget.cutoff == .bytes)
        #expect(budget.hint?.contains("120,000-byte limit after 221 elements") == true)
        let smaller = budget.accept(rowBytes: 1)
        #expect(!smaller)
    }

    @Test func oneByteOverBudget() {
        var budget = MCPSnapshotBudget()
        let first = budget.accept(rowBytes: 120_000)
        #expect(first && budget.cutoff == nil)
        let extra = budget.accept(rowBytes: 1)
        #expect(!extra && budget.cutoff == .bytes)
        #expect(budget.hint?.contains("after 1 element.") == true)
        var empty = MCPSnapshotBudget()
        let oversized = empty.accept(rowBytes: 120_001)
        #expect(!oversized && empty.cutoff == .bytes)
    }
}
