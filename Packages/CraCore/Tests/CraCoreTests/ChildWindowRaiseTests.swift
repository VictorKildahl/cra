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

/// A browser window a web app's launch holds back (#2072) is made but not shown. Ordering one of its panels in ordered
/// the window in with it (AppKit orders a child's parent first): the browser window came up beside the app's.
struct HeldBackChildWindowRaiseTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func aWindowHeldBackForAWebAppWaitsUntilItIsShown() {
        #expect(!ChildWindowRaise.raisesNow(windowVisible: false, onActiveSpace: false, heldBack: true))
        #expect(!ChildWindowRaise.raisesNow(windowVisible: false, onActiveSpace: true, heldBack: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func onceShownItRaisesAsAnyWindow() {
        for visible in [false, true] {
            for active in [false, true] {
                #expect(ChildWindowRaise.raisesNow(windowVisible: visible, onActiveSpace: active, heldBack: false)
                    == ChildWindowRaise.raisesNow(windowVisible: visible, onActiveSpace: active))
            }
        }
        #expect(ChildWindowRaise.raisesNow(windowVisible: true, onActiveSpace: true, heldBack: true))
    }
}
