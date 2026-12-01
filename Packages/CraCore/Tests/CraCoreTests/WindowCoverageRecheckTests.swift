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
}
