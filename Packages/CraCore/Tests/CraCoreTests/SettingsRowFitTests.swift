import CraCore
import Foundation
import Testing

/// Settings rows say what they do in a few words and leave no empty room round their picture (X DM to Victor,
/// 18 Dec 2026: Tab size was "super off, lots of dead space, and lots of text").
struct SettingsRowFitTests {
    private func row(_ title: String, picture: Double? = 62, text: Double = 46, lines: Int = 2,
                     control: Double = 22) -> SettingsRowSize {
        SettingsRowSize(title: title, picture: picture, text: text, detailLines: lines, control: control)
    }

    @Test func rowsThatFitHaveNoProblems() {
        #expect(SettingsRowFit.problems(in: []).isEmpty)
        let rows = [row("Sidebar player"), row("Translucent sidebar", text: 46, lines: 2),
                    row("Crash reports", picture: nil, text: 33, lines: 1)]
        #expect(SettingsRowFit.problems(in: rows).isEmpty)
    }

    /// Tab size as it was: eight lines of description and three sliders beside a 62 pt picture.
    @Test func tabSizeAsItWasDoesNotFit() {
        let rows = [row("Tab size", text: 126, lines: 8, control: 74)]
        #expect(SettingsRowFit.problems(in: rows)
                == ["Tab size: 8 lines of text, at most 2", "Tab size: control 74 pt beside a 62 pt picture",
                    "Tab size: text 126 pt beside a 62 pt picture"])
    }

    /// A row without a picture has the room the picture took, so its description stops at one line.
    @Test func aRowWithoutAPictureTakesOneLine() {
        let rows = [row("Send anonymous data to Cra", picture: nil, text: 62, lines: 3, control: 22),
                    row("Blocking", picture: nil, text: 200, lines: 1, control: 200)]
        #expect(SettingsRowFit.problems(in: rows) == ["Send anonymous data to Cra: 3 lines of text, at most 1"])
    }

    /// Half a point over is rounding; two points over is room left over.
    @Test func aPointOverIsRounding() {
        #expect(SettingsRowFit.problems(in: [row("A", text: 63.4, control: 62.6)]).isEmpty)
        #expect(SettingsRowFit.problems(in: [row("B", text: 64.6)]) == ["B: text 65 pt beside a 62 pt picture"])
    }
}
