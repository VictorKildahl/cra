import Foundation
import Testing
@testable import CraCore

/// Auto Picture in Picture when another app covers the window: looked at again after the window lost key (#1043).
struct WindowCoverageRecheckTests {
    /// After losing key the window is looked at again over five seconds: the app that took over may order its window in
    /// front after the first look, and macOS 26 can keep calling Cra's window visible under it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1043"))
    func aWindowThatLostKeyIsLookedAtAgain() {
        var r = WindowCoverage.Recheck()
        var at: TimeInterval = 0, times: [TimeInterval] = []
        while let wait = r.next() { at += wait; times.append((at * 10).rounded() / 10) }
        #expect(times == [0.3, 0.8, 1.6, 3, 5], "five more looks, the last 5 s after the window lost key")
        #expect(r.next() == nil, "then it stops asking")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1043"))
    func theWindowsInFrontDecideNotMacOSsOcclusion() {
        #expect(WindowCoverage.Recheck.leaves(key: false, screenLocked: false, covered: true), "covered by another app: Picture in Picture")
        #expect(!WindowCoverage.Recheck.leaves(key: true, screenLocked: false, covered: true), "key again: the video stays")
        #expect(!WindowCoverage.Recheck.leaves(key: false, screenLocked: true, covered: true), "a locked screen covers every window")
        #expect(!WindowCoverage.Recheck.leaves(key: false, screenLocked: false, covered: false), "something of it still shows")
    }

    /// GitHub #1126 (0.1.62): ⌘H while a video played opened Picture in Picture. Hiding Cra took the keys from its window
    /// and ordered it off screen, and the looks after it lost key called a window that isn't on screen out of sight.
    /// Hiding the app isn't leaving the tab, as the issue asks. A minimised window, also not on screen, still sends its
    /// video away.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1126"))
    func aHiddenAppLeavesNothing() {
        #expect(!WindowCoverage.Recheck.leaves(key: false, screenLocked: false, appHidden: true, covered: true),
                "Cra hidden (⌘H): the video stays in its tab")
        #expect(WindowCoverage.Recheck.leaves(key: false, screenLocked: false, appHidden: false, covered: true),
                "minimised or covered, Cra not hidden: Picture in Picture")
    }
}
