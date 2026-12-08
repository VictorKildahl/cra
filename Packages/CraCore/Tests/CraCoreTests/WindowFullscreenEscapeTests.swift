import CraCore
import Foundation
import Testing

/// Esc and the toast in a window the user made full screen, as in Arc (#1398: tonibiocic's Arc, 8 Dec 2026).
struct WindowFullscreenEscapeTests {
    private static let full = WindowFullscreenEscape.Window(fullscreen: true, pageFullscreen: false, libraryShown: false, pageShown: true)
    private static let hint: TimeInterval = 3

    /// A press that goes to the page and comes back unused, as Cra's key hooks see it.
    private static func pageLeaves(_ esc: inout WindowFullscreenEscape, at time: TimeInterval,
                                   window: WindowFullscreenEscape.Window = full) -> WindowFullscreenEscape.Outcome {
        #expect(esc.press(at: time, offerTime: hint, isRepeat: false, origin: .reachingPage, window: window) == .notMine)
        return esc.press(at: time, offerTime: hint, isRepeat: false, origin: .pageLeftIt, window: window)
    }

    /// A press the page uses (preventDefault, a dialog closing, marked text dropped): it never comes back.
    private static func pageUses(_ esc: inout WindowFullscreenEscape, at time: TimeInterval) {
        #expect(esc.press(at: time, offerTime: hint, isRepeat: false, origin: .reachingPage, window: full) == .notMine)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func theUsersFullScreenSaysHowToLeave() {
        #expect(WindowFullscreenEscape.entryToast(enteredForPage: false, restored: false) == .exitFullscreen)
        #expect(ExclusiveAccessNotice.Toast.exitFullscreen.text == "To exit full screen, press ⎋.")
        // A page that took the window there has its own toast (#1373): not a second one.
        #expect(WindowFullscreenEscape.entryToast(enteredForPage: true, restored: false) == nil)
        // Cra putting it back at launch, from the menu bar or for a new window (#426): the user didn't just ask.
        #expect(WindowFullscreenEscape.entryToast(enteredForPage: false, restored: true) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func aPressThePageLeftOffersTheNextAndThatOneLeaves() {
        var esc = WindowFullscreenEscape()
        #expect(Self.pageLeaves(&esc, at: 10) == .offerAgain)
        #expect(Self.pageLeaves(&esc, at: 11) == .exitFullscreen)
        // After leaving, the next press starts over.
        #expect(Self.pageLeaves(&esc, at: 12) == .offerAgain)
        #expect(WindowFullscreenEscape.againKeys == "⎋")
        #expect(WindowFullscreenEscape.againText == "again to exit fullscreen")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func pressesThePageUsesNeverCount() {
        var esc = WindowFullscreenEscape()
        // Two nested dialogs closed by two quick presses: no hint, no leaving.
        Self.pageUses(&esc, at: 10)
        Self.pageUses(&esc, at: 10.3)
        // The press after them, left alone, only offers.
        #expect(Self.pageLeaves(&esc, at: 10.6) == .offerAgain)
        // A used press after the hint takes it back: the next unused one offers again rather than leave.
        Self.pageUses(&esc, at: 11)
        #expect(Self.pageLeaves(&esc, at: 11.5) == .offerAgain)
        #expect(Self.pageLeaves(&esc, at: 12) == .exitFullscreen)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func aPressAfterTheHintIsGoneOffersAgain() {
        var esc = WindowFullscreenEscape()
        #expect(Self.pageLeaves(&esc, at: 10) == .offerAgain)
        #expect(Self.pageLeaves(&esc, at: 14) == .offerAgain)
        #expect(Self.pageLeaves(&esc, at: 15) == .exitFullscreen)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func heldEscNeverLeaves() {
        var esc = WindowFullscreenEscape()
        #expect(Self.pageLeaves(&esc, at: 10) == .offerAgain)
        // A page's game or editor holding Esc: the repeats are the page's.
        for t in [10.5, 11] {
            #expect(esc.press(at: t, offerTime: Self.hint, isRepeat: true, origin: .reachingPage, window: Self.full) == .notMine)
            #expect(esc.press(at: t, offerTime: Self.hint, isRepeat: true, origin: .pageLeftIt, window: Self.full) == .notMine)
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func nothingCountsOnTheWayInOrOut() {
        var esc = WindowFullscreenEscape()
        var moving = Self.full
        moving.transitioning = true
        moving.libraryShown = true
        moving.pageShown = false
        // The Library with no page: one press leaves; a second while AppKit is still on the way out would toggle back.
        #expect(esc.press(at: 10, offerTime: Self.hint, isRepeat: false, origin: .window, window: moving) == .ignore)
        moving.libraryShown = false
        moving.pageShown = true
        #expect(Self.pageLeaves(&esc, at: 10.2, window: moving) == .ignore)
        // Once in, presses count from scratch.
        #expect(Self.pageLeaves(&esc, at: 11) == .offerAgain)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func aFieldBeingEditedKeepsIt() {
        var esc = WindowFullscreenEscape()
        var editing = Self.full
        editing.editingText = true
        #expect(esc.press(at: 10, offerTime: Self.hint, isRepeat: false, origin: .window, window: editing) == .notMine)
        #expect(esc.press(at: 10.5, offerTime: Self.hint, isRepeat: false, origin: .window, window: editing) == .notMine)
        // Nothing in the window used it: the window's.
        #expect(esc.press(at: 11, offerTime: Self.hint, isRepeat: false, origin: .window, window: Self.full) == .offerAgain)
        #expect(esc.press(at: 11.5, offerTime: Self.hint, isRepeat: false, origin: .window, window: Self.full) == .exitFullscreen)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func theLibraryClosesFirstOverAPageAndLeavesAtOnceWithout() {
        var esc = WindowFullscreenEscape()
        var library = Self.full
        library.libraryShown = true
        // Over a page: the Library's (LibraryEscape), then two presses leave.
        #expect(esc.press(at: 10, offerTime: Self.hint, isRepeat: false, origin: .window, window: library) == .notMine)
        #expect(Self.pageLeaves(&esc, at: 10.5) == .offerAgain)
        #expect(Self.pageLeaves(&esc, at: 11) == .exitFullscreen)
        // No page open: the Library's ⎋ leaves full screen at once.
        library.pageShown = false
        #expect(esc.press(at: 20, offerTime: Self.hint, isRepeat: false, origin: .window, window: library) == .exitFullscreen)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func notTheWindowsOutsideItsOwnFullScreen() {
        var esc = WindowFullscreenEscape()
        var plain = Self.full
        plain.fullscreen = false
        #expect(Self.pageLeaves(&esc, at: 10, window: plain) == .notMine)
        #expect(Self.pageLeaves(&esc, at: 10.5, window: plain) == .notMine)
        #expect(esc.press(at: 10.7, offerTime: Self.hint, isRepeat: false, origin: .window, window: plain) == .notMine)
        // A page's own full screen in it: Esc leaves only the page's (PageFullscreenWindow), and counts for nothing.
        var page = Self.full
        page.pageFullscreen = true
        #expect(Self.pageLeaves(&esc, at: 11, window: page) == .notMine)
        #expect(Self.pageLeaves(&esc, at: 11.5) == .offerAgain)
        esc.reset()
        #expect(Self.pageLeaves(&esc, at: 12) == .offerAgain)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func aPressThePageUsedStillCountsWhenTheKeysMoveToTheWindow() {
        var esc = WindowFullscreenEscape()
        #expect(Self.pageLeaves(&esc, at: 10) == .offerAgain)
        // The page uses the next press (a dialog closing), then a click in the sidebar takes the keys off the page.
        Self.pageUses(&esc, at: 10.5)
        #expect(esc.press(at: 11, offerTime: Self.hint, isRepeat: false, origin: .window, window: Self.full) == .offerAgain)
        #expect(esc.press(at: 11.5, offerTime: Self.hint, isRepeat: false, origin: .window, window: Self.full) == .exitFullscreen)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func aToastInTheHintsPlaceTakesItsOfferAway() {
        var esc = WindowFullscreenEscape()
        #expect(Self.pageLeaves(&esc, at: 10) == .offerAgain)
        // ⇧⌘C put "Copied Current URL" where the hint was: the next press offers again, and only then leaves.
        var replaced = Self.full
        replaced.hintShown = false
        #expect(Self.pageLeaves(&esc, at: 11, window: replaced) == .offerAgain)
        #expect(Self.pageLeaves(&esc, at: 11.5) == .exitFullscreen)
    }
}
