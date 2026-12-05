import CraCore
import Testing

struct FullScreenWindowCloseTests {
    /// macOS 27 left a window's full-screen Space behind when the window closed on it, black and empty in Mission
    /// Control. There a window in full screen leaves it before it closes, and a second close while it does waits.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1238"))
    func aWindowClosedInFullScreenOnMacOS27LeavesFullScreenFirst() {
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: 27) == .leaveFullScreenFirst)
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: 28) == .leaveFullScreenFirst)
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: true, macOSMajor: 27) == .waitForExit)
        #expect(FullScreenWindowClose(fullScreen: false, leavingToClose: false, macOSMajor: 27) == .close)
    }

    /// On macOS 26 AppKit's own close takes the Space away: the window closes at once, as before. Scenarios there
    /// take the macOS 27 way to try it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1238"))
    func onMacOS26TheWindowClosesAtOnce() {
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: 26) == .close)
        #expect(FullScreenWindowClose(fullScreen: false, leavingToClose: false, macOSMajor: 26) == .close)
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: 26, alwaysLeaveFirst: true) == .leaveFullScreenFirst)
    }

    /// The wait for the way out has an end, past AppKit's animation.
    @Test func theWaitEnds() {
        #expect(FullScreenWindowClose.longestWait >= 1 && FullScreenWindowClose.longestWait <= 5)
    }
}
