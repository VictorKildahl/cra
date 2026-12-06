import Testing
@testable import CraCore

/// Brady's export said "its Picture in Picture a second on: windows=0" after Cra asked Meet for its window on a switch to
/// his Personal space: never opened, or opened and closed by Chrome within the second? The watch tells them apart.
struct CallWindowWatchTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1044"))
    func tellsANeverOpenedWindowFromOneClosedAgain() {
        var never = CallWindowWatch()
        for ms in stride(from: 50, through: 1000, by: 50) { never.look(at: ms, windows: 0) }
        #expect(never.summary == "no window opened")

        var stays = CallWindowWatch()
        stays.look(at: 50, windows: 0)
        stays.look(at: 100, windows: 1)
        stays.look(at: 150, windows: 1)
        #expect(stays.summary == "opened after 100 ms")

        var closed = CallWindowWatch()
        closed.look(at: 50, windows: 0)
        closed.look(at: 100, windows: 1)
        closed.look(at: 150, windows: 0)
        closed.look(at: 200, windows: 0)
        #expect(closed.summary == "opened after 100 ms, closed after 150 ms")

        // Up again after a gap (Chrome's window shown a second time): it counts as up.
        closed.look(at: 250, windows: 1)
        #expect(closed.summary == "opened after 100 ms")
    }
}
