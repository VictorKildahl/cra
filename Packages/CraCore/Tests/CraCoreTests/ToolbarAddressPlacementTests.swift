import CoreGraphics
import Testing
@testable import CraCore

/// The normal toolbar's address sits centred on the bar, as Arc centres it on the window whatever buttons are at
/// either end (GitHub #1357). Cra centred it between the button groups, so with four buttons on the left and three on
/// the right "github.com" sat right of the middle.
struct ToolbarAddressPlacementTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1357"))
    func theAddressIsCentredOnTheBarNotBetweenTheButtons() {
        // The reporter's 806 pt window, sidebar hidden: ⊟ ← → ↻ end at 160, the extension, sliders and Split View start
        // at 680. Between the groups the middle is 420; the bar's is 403.
        let x = ToolbarAddressPlacement.x(width: 120, barWidth: 806, leftEnd: 160, rightStart: 680, gap: 14)
        #expect(x + 60 == 403)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1357"))
    func aLongAddressMovesOnlyAsFarAsTheButtonsNeed() {
        // Centred, a 440 pt address would start at 183 and end at 623: past the right group (at 600, 14 pt clear).
        let x = ToolbarAddressPlacement.x(width: 440, barWidth: 806, leftEnd: 100, rightStart: 614, gap: 14)
        #expect(x == 160, "ends 14 pt before the right group at 614")
        #expect(x >= 100 + 14, "and still clear of the left group")
        // On the other side too.
        #expect(ToolbarAddressPlacement.x(width: 440, barWidth: 806, leftEnd: 200, rightStart: 720, gap: 14) == 214)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1357"))
    func anAddressFillingTheRoomTakesAllOfIt() {
        #expect(ToolbarAddressPlacement.x(width: 492, barWidth: 806, leftEnd: 160, rightStart: 680, gap: 14) == 174)
        // Wider than the room (the bar never asks, but it can't go past the left group).
        #expect(ToolbarAddressPlacement.x(width: 600, barWidth: 806, leftEnd: 160, rightStart: 680, gap: 14) == 174)
    }
}
