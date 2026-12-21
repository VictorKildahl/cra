import Testing
@testable import CraCore

struct BoostHistoryTests {
    @Test func aDragUndoesAllPreviewsTogether() {
        var history = BoostHistory()
        let start = Boost(host: "example.com")
        var boost = start
        history.editing(true, current: boost)
        for value in [0.2, 0.4, 0.6] {
            history.record(boost)
            boost.strength = value
        }
        history.editing(false, current: boost)
        #expect(history.popLast() == start)
        #expect(history.isEmpty)
    }

    @Test func returningToTheStartingValueKeepsThePreviousUndoStep() {
        var history = BoostHistory()
        let start = Boost(host: "example.com")
        var boost = start
        history.record(start)
        boost.invert.toggle()
        history.editing(true, current: boost)
        history.editing(false, current: boost)
        #expect(history.popLast() == start)
        #expect(history.isEmpty)
    }
}
