import CraCore
import Foundation
import Testing

struct FullScreenEntryTests {
    /// ⌘N from a window in full screen asks the new window to go there, and the window asks again as it shows. On
    /// macOS 27 AppKit's style doesn't say full screen yet at the second ask, which toggled it back mid-move: a
    /// window-sized window in a black Space with no buttons, and no command bar.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aSecondAskWhileTheWindowIsOnItsWayInIsLeftAlone() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.entering)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .wait,
                "AppKit's style still says windowed: the second ask waits instead of toggling back")
        entry.ended()
        #expect(!entry.entering)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: true) == .skip, "once there, nothing to do")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aWindowNotMeantForFullScreenOrNotShownIsLeftAsItIs() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: false, wantsFullScreen: true, inFullScreen: false) == .skip)
        #expect(entry.ask(visible: true, wantsFullScreen: false, inFullScreen: false) == .skip)
        #expect(!entry.entering)
        // A failed entry (behind a locked screen, #426) lets the next ask try again.
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        entry.ended()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func anEntryAppKitNeverAnswersStopsHoldingLaterAsks() {
        var entry = FullScreenEntry()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, now: t0) == .toggle)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, now: t0 + 1) == .wait)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false,
                          now: t0 + FullScreenEntry.answerWithin + 1) == .toggle, "no answer in time: try again")
    }
}
