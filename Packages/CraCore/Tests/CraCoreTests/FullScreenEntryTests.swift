import CraCore
import Foundation
import Testing

struct FullScreenEntryTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1318"))
    func newWindowTransition() {
        #expect(!FullScreenEntry.needsCustomTransition(macOSMajor: 26))
        #expect(FullScreenEntry.needsCustomTransition(macOSMajor: 27))
        #expect(FullScreenEntry.needsCustomTransition(macOSMajor: 28))
    }

    /// ⌘N from a window in full screen asks the new window to go there, and the window asks again as it shows. On
    /// macOS 27 AppKit's style doesn't say full screen yet at the second ask, which toggled it back mid-move: a
    /// window-sized window in a black Space with no buttons, and no command bar.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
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

    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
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

    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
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
    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
    func aWindowNotYetOnTheActiveSpaceIsAskedAgain() {
        var entry = FullScreenEntry()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: false, now: t0) == .notYet)
        #expect(!entry.entering, "nothing toggled yet")
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false, onActiveSpace: true, now: t0 + 0.1) == .toggle)
        #expect(entry.entering)
    }

    /// Never on the active Space (it stays on another desktop): after a while it goes in from where it is, as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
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
    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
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
    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
    func aFailedEntryBehindALockedScreenIsNotRetried() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: true) == .giveUp)
        #expect(!entry.entering)
    }

    /// After a restart Cra can start behind the lock screen, where macOS fails every entry. Cra gave up there and nothing
    /// asked again, so a window quit in full screen stayed windowed. It is owed to the unlock, once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2587"))
    func anEntryFailedBehindALockedScreenIsAskedAgainOnceUnlocked() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: true) == .giveUp)
        do { let asks = entry.unlocked(); #expect(asks) }
        do { let asks = entry.unlocked(); #expect(!asks, "one unlock, one ask") }
        // The try after the unlock has a retry of its own, and failing in plain sight owes nothing.
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: false) == .retry)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: false) == .giveUp)
        do { let asks = entry.unlocked(); #expect(!asks) }
    }

    /// The window got to full screen before the unlock was heard: nothing is owed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2587"))
    func aWindowThatGotThereOwesTheUnlockNothing() {
        var entry = FullScreenEntry()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: true) == .giveUp)
        entry.ended()
        do { let asks = entry.unlocked(); #expect(!asks) }
    }

    /// A 16" MacBook Pro's full-screen window ends below the camera housing: 1728x1084 on a 1728x1117 screen. The log
    /// line called that "doesn't fill it", the same as the window-sized window in a black Space it is there to show.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1289"))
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

    /// #1318 on macOS 27.2.1 with 0.1.69: ⌘N and ⇧⌘N from a window in full screen showed the new window windowed first and
    /// took it into full screen half a second later. macOS 27 gave the windowed window a Space of its own, which the entry
    /// then left behind ("Fullscreen" in Mission Control), with a two-step animation; Safari and Chrome open straight into
    /// full screen. The window is asked into full screen before it is shown, so it never shows windowed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1318"))
    func aNewWindowMeantForFullScreenGoesThereBeforeItShows() {
        var entry = FullScreenEntry()
        do { let asked = entry.askBeforeShowing(wantsFullScreen: true, inFullScreen: false); #expect(asked) }
        #expect(entry.entering)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .wait,
                "the window's own ask as it shows waits for the entry under way")
        entry.ended()
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: true) == .skip)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1318"))
    func onlyAWindowMeantForFullScreenAndNotOnItsWayGoesThereBeforeItShows() {
        var entry = FullScreenEntry()
        do { let asked = entry.askBeforeShowing(wantsFullScreen: false, inFullScreen: false); #expect(!asked) }
        do { let asked = entry.askBeforeShowing(wantsFullScreen: true, inFullScreen: true); #expect(!asked) }
        #expect(!entry.entering)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        do { let asked = entry.askBeforeShowing(wantsFullScreen: true, inFullScreen: false); #expect(!asked, "an entry is under way already") }
    }

    /// A failed entry from before the window showed is tried once more, as one asked once it showed (#1289).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1318"))
    func aFailedEntryFromBeforeTheWindowShowedIsTriedOnceMore() {
        var entry = FullScreenEntry()
        do { let asked = entry.askBeforeShowing(wantsFullScreen: true, inFullScreen: false); #expect(asked) }
        #expect(entry.failed(screenLocked: false) == .retry)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(entry.failed(screenLocked: false) == .giveUp)
    }

    /// A new window with no tab holds its hidden sidebar out (#483) in a panel of its own. Put on screen while the window
    /// was still on its way into full screen, the panel was one more window for macOS to place (#1318); it comes out once
    /// the window is there, or once the entry failed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1318"))
    func theHeldOutSidebarWaitsForTheEntry() {
        var entry = FullScreenEntry()
        #expect(entry.letsSidebarOut)
        do { let asked = entry.askBeforeShowing(wantsFullScreen: true, inFullScreen: false); #expect(asked) }
        #expect(!entry.letsSidebarOut)
        entry.ended()
        #expect(entry.letsSidebarOut)
        #expect(entry.ask(visible: true, wantsFullScreen: true, inFullScreen: false) == .toggle)
        #expect(!entry.letsSidebarOut)
        _ = entry.failed(screenLocked: true)
        #expect(entry.letsSidebarOut)
    }

    /// crash-close-entering-full-screen (1.0.4, macOS 27): ⇧⌘W while ⌘N's window slid into full screen asked AppKit for
    /// the way out of a full screen it wasn't in yet. A toggle waits while the window says full screen on its way in.
    @Test(.bug(id: "crash-close-entering-full-screen"))
    func aWayOutWaitsForTheWayIn() {
        #expect(FullScreenEntry.holdsToggle(entering: true, styleSaysFullScreen: true))
        // In, or on the way out: AppKit's own to do. Not styled yet: the toggle that brings it in.
        #expect(!FullScreenEntry.holdsToggle(entering: false, styleSaysFullScreen: true))
        #expect(!FullScreenEntry.holdsToggle(entering: true, styleSaysFullScreen: false))
        #expect(!FullScreenEntry.holdsToggle(entering: false, styleSaysFullScreen: false))
    }
}
