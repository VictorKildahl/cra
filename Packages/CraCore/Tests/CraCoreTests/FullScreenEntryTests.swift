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

    /// 0.1.67 on macOS 27.2.1: ⌘N's window was asked into full screen in the same turn that showed it, before it was on
    /// the Space it shows on. AppKit made the full-screen Space and failed the entry 0.07 s in: the window stayed
    /// windowed in a black "Fullscreen" Space, and the green button made a second one. The ask waits until the window
    /// is on the active Space, as Chromium posts its own toggle instead of making it at once.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aWindowNotYetOnTheActiveSpaceIsAskedAgain() {
        var entry = FullScreenEntry()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: false, now: t0) == .notYet)
        #expect(!entry.entering, "nothing toggled yet")
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: true, now: t0 + 0.1) == .toggle)
        #expect(entry.entering)
    }

    /// Never on the active Space (it stays on another desktop): after a while it goes in from where it is, as before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aWindowThatNeverReachesTheActiveSpaceGoesInAfterAWhile() {
        var entry = FullScreenEntry()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: false, now: t0) == .notYet)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: false,
                          now: t0 + FullScreenEntry.spaceWithin - 0.01) == .notYet)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: false,
                          now: t0 + FullScreenEntry.spaceWithin) == .toggle)
    }

    /// AppKit fails Cra's own entry: it tries once more when the move has settled, then gives up, and what was to happen
    /// once there (⌘N's command bar) happens in the window as it is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aFailedEntryIsTriedOnceMore() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: false) == .retry)
        #expect(!entry.entering, "the next ask toggles again")
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: false) == .giveUp, "only once")
        // A later entry, after one that got there, gets its own retry.
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        entry.ended()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: false) == .retry)
    }

    /// Behind a locked screen (#426) an entry fails every time: it waits for the unlock, which asks again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aFailedEntryBehindALockedScreenIsNotRetried() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: true) == .giveUp)
        #expect(!entry.entering)
    }

    /// A 16" MacBook Pro's full-screen window ends below the camera housing: 1728x1084 on a 1728x1117 screen. The log
    /// line called that "doesn't fill it", the same as the window-sized window in a black Space it is there to show.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1289"))
    func aWindowBelowTheCameraHousingFillsItsScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        #expect(FullScreenEntry.fills(window: CGRect(x: 0, y: 0, width: 1728, height: 1084), screen: screen, topInset: 32),
                "measured on this Mac: the safe-area inset says 32, the window ends 33 pt down")
        #expect(FullScreenEntry.fills(window: screen, screen: screen, topInset: 32))
        #expect(FullScreenEntry.fills(window: screen, screen: screen, topInset: 0))
        #expect(!FullScreenEntry.fills(window: CGRect(x: 0, y: 0, width: 1728, height: 1084), screen: screen, topInset: 0),
                "no camera housing: a shorter window doesn't fill it")
        #expect(!FullScreenEntry.fills(window: CGRect(x: 164, y: 108, width: 1400, height: 900), screen: screen, topInset: 32),
                "the window-sized window in a black Space")
    }
}
