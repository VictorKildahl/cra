import Foundation
import Testing
@testable import CraCore

struct BoostControlTests {
    @Test func shufflePreservesEdits() {
        var boost = Boost(host: "example.com")
        boost.css = "body { color: red }"
        boost.js = "const value = 1"
        boost.zapped = [".banner"]
        let original = boost
        boost.shuffleAppearance()
        #expect(boost.id == original.id && boost.host == original.host)
        #expect(boost.css == original.css && boost.js == original.js && boost.zapped == original.zapped)
        #expect(boost.strength > 0 && boost.font != nil)
        #expect([0.9, 1, 1.1, 1.25, 1.5].contains(boost.textScale))
    }

    @Test func cycles() {
        var b = Boost(host: "example.com")
        #expect((0..<5).map { _ in b.cycleSize(); return b.textScale } == [1.1, 1.25, 1.5, 0.9, 1])
        #expect((0..<4).map { _ in b.cycleCase(); return b.textCase } == [Boost.TextCase.upper, .lower, .capitalize, .none])
    }
}
