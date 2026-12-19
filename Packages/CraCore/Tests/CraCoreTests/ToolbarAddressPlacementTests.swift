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

    /// The reporter's 806 pt bar again: the room between the groups runs from 160 to 680.
    private func frame(_ alignment: AddressAlignment, editing: Bool, shown: CGFloat = 120, full: CGFloat = 300) -> (x: CGFloat, width: CGFloat) {
        ToolbarAddressPlacement.frame(shown: shown, full: full, editing: editing, barWidth: 806, leftEnd: 160, rightStart: 680,
                                      alignment: alignment)
    }

    @Test func centredAtRestAsBefore() {
        let f = frame(.center, editing: false)
        #expect(f.width == 120 && f.x == ToolbarAddressPlacement.x(width: 120, barWidth: 806, leftEnd: 160, rightStart: 680, gap: 14))
    }

    @Test func centredTheEditWidensAboutTheMiddleToShowTheWholeURL() {
        let f = frame(.center, editing: true)
        #expect(f.width == 300, "as wide as the whole URL")
        #expect(f.x + f.width / 2 == 403, "still on the bar's middle")
        // A URL longer than the room takes the room, 8 pt in from each group, as the edit always did.
        let long = frame(.center, editing: true, full: 900)
        #expect(long.x == 168 && long.width == 504)
        // Never narrower than it was at rest (Show Full URL already shows all of it).
        #expect(frame(.center, editing: true, shown: 320, full: 300).width == 320)
    }

    @Test func onTheLeftTheEditStartsWhereTheAddressIs() {
        let rest = frame(.leading, editing: false), edit = frame(.leading, editing: true)
        #expect(rest.x == 168 && rest.width == 120)
        #expect(edit.x == rest.x, "a click to edit doesn't move it")
        #expect(edit.width == 504, "the edit takes the room, as before")
    }
}

/// Little Window's and Peek's bars place their address with the same rule.
struct AddressAlignmentTests {
    @Test func centredMovesOnlyAsFarAsTheRoomNeeds() {
        #expect(AddressAlignment.center.x(width: 100, middle: 200, lo: 50, hi: 350) == 150)
        #expect(AddressAlignment.center.x(width: 100, middle: 200, lo: 180, hi: 350) == 180)
        #expect(AddressAlignment.center.x(width: 100, middle: 200, lo: 50, hi: 220) == 120)
    }

    @Test func leftStartsAtTheRoom() {
        #expect(AddressAlignment.leading.x(width: 100, middle: 200, lo: 50, hi: 350) == 50)
    }
}
