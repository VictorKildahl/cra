import CraCore
import Testing

struct ChildWindowRaiseTests {
    /// GitHub #1774: a full-screen window on its own Space got its shared page back while another window was in use,
    /// put its panels back on top there, and macOS switched to its Space. It waits until it is back in sight.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1774"))
    func aWindowOnAnotherSpaceWaitsUntilItIsBack() {
        #expect(!ChildWindowRaise.raisesNow(windowVisible: true, onActiveSpace: false))
    }

    /// The window on the Space in front, and one not on screen at all, reorder at once as before.
    @Test func everyOtherWindowRaisesAtOnce() {
        #expect(ChildWindowRaise.raisesNow(windowVisible: true, onActiveSpace: true))
        #expect(ChildWindowRaise.raisesNow(windowVisible: false, onActiveSpace: false))
    }
}
