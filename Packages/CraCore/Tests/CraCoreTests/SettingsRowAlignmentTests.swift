import CraCore
import Foundation
import Testing

/// Settings rows line up (Victor, 11 Dec 2026): the player's rows set in 24 pt under Sidebar player, the toolbar's under
/// a parent that had moved to General, and Archive Little Windows as text among pictures read as misaligned.
struct SettingsRowAlignmentTests {
    private let card = UUID(), other = UUID()
    private func row(_ title: String?, card: UUID? = nil, pictured: Bool = true, x: Double = 290) -> SettingsLaidOutRow {
        SettingsLaidOutRow(title: title, card: card ?? self.card, pictured: pictured, minX: x)
    }

    @Test func linedUpRowsHaveNoProblems() {
        #expect(SettingsRowAlignment.problems(in: []).isEmpty)
        let rows = [row("Sidebar player"), row("Player in the space’s colour"), row("Player with artwork"),
                    row("Warn before quitting", card: other, pictured: false)]
        #expect(SettingsRowAlignment.problems(in: rows).isEmpty)
    }

    /// The rows that hang on Sidebar player, set in as they were.
    @Test func aSetInRowIsOutOfLine() {
        let rows = [row("Sidebar player"), row("Player in the space’s colour", x: 314), row("Player with artwork", x: 314),
                    row("Space header", card: other)]
        #expect(SettingsRowAlignment.problems(in: rows)
                == ["Player in the space’s colour at +24", "Player with artwork at +24"])
    }

    /// Archive Little Windows, text set in to where the pictures' text starts and with no picture of its own.
    @Test func aTextRowAmongPicturesIsOutOfLine() {
        let rows = [row("Open Little Window"), row("Links from other apps open in Little Window"),
                    row(nil, pictured: false, x: 398)]
        #expect(SettingsRowAlignment.problems(in: rows)
                == ["a row in the card of Open Little Window at +108", "a row in the card of Open Little Window without a picture"])
    }

    /// Rows without pictures are fine in a card of their own, and a lone row without a card says so.
    @Test func plainCardsAndUntitledRows() {
        let rows = [row("Dark websites"), row("Enable Picture in Picture", card: other, pictured: false)]
        #expect(SettingsRowAlignment.problems(in: rows).isEmpty)
        let lone = [row("A"), row("B"), SettingsLaidOutRow(title: nil, card: nil, pictured: false, minX: 300)]
        #expect(SettingsRowAlignment.problems(in: lone) == ["a row without a title at +10"])
    }
}
