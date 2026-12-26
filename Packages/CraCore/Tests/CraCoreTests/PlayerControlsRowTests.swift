import Testing
@testable import CraCore

struct PlayerControlsRowTests {
    /// Arc 1.176.1's glyph centres in a 282 pt card (Risengan's 2x capture, PR #2764): within a pixel of each. With a
    /// 19 pt slot for the volume, next sat 1.5 pt too far left.
    @Test func theControlsSitWhereArcsDo() {
        let arc = [22, 83, 140.75, 199, 260]
        for (ours, theirs) in zip(PlayerControlsRow.centres(width: 282), arc) {
            #expect(abs(ours - theirs) <= 0.5)
        }
    }

    /// The favicon and the volume keep their distance to the card's edges, and the rest share what is between.
    @Test func aWiderCardSharesTheRoomBetweenTheControls() {
        let narrow = PlayerControlsRow.centres(width: 200), wide = PlayerControlsRow.centres(width: 300)
        #expect(narrow.count == 5 && narrow.first == 22 && wide.first == 22)
        #expect(200 - narrow[4] == 21.5 && 300 - wide[4] == 21.5)
        #expect(wide[2] - narrow[2] == 50)
    }
}
