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

    /// Arc's Shuffle also moved the advanced controls, inversion, case and zoom, and kept a Zap (#2320 item 29).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func shuffleVariesEveryVisualSetting() {
        var boost = Boost(host: "example.com")
        boost.zapped = [".banner"]
        let shuffles = (0..<60).map { _ in boost.shuffleAppearance(); return boost }
        #expect(Set(shuffles.map(\.hue)).count > 1 && Set(shuffles.map(\.strength)).count > 1 && Set(shuffles.map(\.darkHue)).count > 1)
        #expect(Set(shuffles.map(\.invert)).count > 1 && Set(shuffles.map(\.font)).count > 1)
        #expect(Set(shuffles.map(\.textScale)).count > 1 && Set(shuffles.map(\.textCase)).count > 1)
        for slider in [\Boost.contrast, \.brightness, \.saturation] {
            let values = shuffles.map { $0[keyPath: slider] }
            #expect(Set(values).count > 1)
            #expect(values.allSatisfy { (25...75).contains($0) }, "a shuffled page can still be read")
        }
        #expect(shuffles.allSatisfy { $0.zapped == [".banner"] })
    }

    /// Arc's Case button: Original, Uppercase, Lowercase, Capitalize and round again. Its font grid has Helvetica Neue
    /// second and Wingdings last.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theCaseButtonCyclesAndTheFontGridIsArcs() {
        var b = Boost(host: "example.com")
        #expect((0..<4).map { _ in b.cycleCase(); return b.textCase } == [Boost.TextCase.upper, .lower, .capitalize, .none])
        let grid = Boost.editorFontIndices.map { Boost.fonts[$0] }
        #expect(grid[1] == "Helvetica Neue" && grid.last == "Wingdings")
    }

    @Test func cycles() {
        var b = Boost(host: "example.com")
        #expect((0..<5).map { _ in b.cycleSize(); return b.textScale } == [1.1, 1.25, 1.5, 0.9, 1])
        #expect((0..<4).map { _ in b.cycleCase(); return b.textCase } == [Boost.TextCase.upper, .lower, .capitalize, .none])
    }
}
