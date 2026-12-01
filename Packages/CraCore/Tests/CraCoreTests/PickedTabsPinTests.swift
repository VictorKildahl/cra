import Foundation
import Testing
@testable import CraCore

/// ⌘D with tabs picked pins or unpins every pick, not only the open one (GitHub #1018).
struct PickedTabsPinTests {
    private let a = UUID(), b = UUID(), c = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1018"))
    func pinningTakesEveryPickInOrder() {
        let m = PickedTabsPin.moves(picks: [(a, false), (b, false), (c, false)], openPinned: false)
        #expect(m.pin && m.order == [a, b, c], "appended to Pinned top first, they keep their order")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1018"))
    func unpinningTakesEveryPickBottomFirst() {
        let m = PickedTabsPin.moves(picks: [(a, true), (b, true), (c, true)], openPinned: true)
        #expect(!m.pin && m.order == [c, b, a], "each goes to the top of Today, so the last goes first and they keep their order")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1018"))
    func picksAlreadyThereStay() {
        let m = PickedTabsPin.moves(picks: [(a, true), (b, false), (c, false)], openPinned: false)
        #expect(m.pin && m.order == [b, c], "the open tab was in Today: the picks go to Pinned, the one there stays")
    }
}
