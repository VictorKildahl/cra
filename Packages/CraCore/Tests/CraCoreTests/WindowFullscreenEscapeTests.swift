import CraCore
import Foundation
import Testing

/// The browser window's own full screen: Arc's toast on the way in, and Esc out of it (#1398).
struct WindowFullscreenEscapeTests {
    let esc: UInt16 = 53
    let shift: UInt = 1 << 17, command: UInt = 1 << 20

    func press(_ e: inout WindowFullscreenEscape, at time: TimeInterval, keyCode: UInt16 = 53, modifiers: UInt = 0,
               isRepeat: Bool = false, full: Bool = true, pageFull: Bool = false, page: Bool = true,
               editing: Bool = false) -> WindowFullscreenEscape.Outcome {
        e.press(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, at: time, windowFullscreen: full,
                pageFullscreen: pageFull, pageHasKeys: page, editingText: editing, offerTime: 4.85)
    }

    /// Going full screen by the green button or ⌃⌘F says how to leave, as Arc 1.175 does; a page's video that took the
    /// window there shows the page's own toast instead.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func goingFullScreenSaysHowToLeave() {
        #expect(WindowFullscreenEscape.enterToast(forPage: false) == .exitFullscreen)
        #expect(WindowFullscreenEscape.enterToast(forPage: false)?.text == "To exit full screen, press ⎋.")
        #expect(WindowFullscreenEscape.enterToast(forPage: true) == nil)
    }

    /// With a page's keys, the first Esc is the page's and offers the next; the next, while the toast shows, leaves.
    /// Too late, it offers again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func escapeInAPageLeavesOnTheSecondPress() {
        var e = WindowFullscreenEscape()
        #expect(press(&e, at: 10) == .offerAgain)
        #expect(press(&e, at: 11) == .leave)
        #expect(press(&e, at: 12) == .offerAgain)
        #expect(press(&e, at: 30) == .offerAgain)
        e.reset()
        #expect(press(&e, at: 31) == .offerAgain)
    }

    /// Esc that reaches the window, with no page holding the keys (the Library with no page, the sidebar), leaves at
    /// once, and a page's press after it starts over.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func escapeThatReachesTheWindowLeavesAtOnce() {
        var e = WindowFullscreenEscape()
        #expect(press(&e, at: 10, page: false) == .leave)
        #expect(press(&e, at: 11) == .offerAgain)
        #expect(press(&e, at: 12, page: false) == .leave)
        #expect(press(&e, at: 13) == .offerAgain)
    }

    /// Not this rule's: outside full screen, in a page's own full screen (its rules first), another key, Esc with ⇧ or
    /// ⌘, a held key's repeat, or a text field being edited. None of them starts the "again" either.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1398"))
    func otherPressesPass() {
        var e = WindowFullscreenEscape()
        #expect(press(&e, at: 1, full: false) == .pass)
        #expect(press(&e, at: 1, full: false, page: false) == .pass)
        #expect(press(&e, at: 2, pageFull: true) == .pass)
        #expect(press(&e, at: 3, keyCode: 36) == .pass)
        #expect(press(&e, at: 4, modifiers: shift) == .pass)
        #expect(press(&e, at: 5, modifiers: command, page: false) == .pass)
        #expect(press(&e, at: 6, isRepeat: true) == .pass)
        #expect(press(&e, at: 7, page: false, editing: true) == .pass)
        #expect(press(&e, at: 8) == .offerAgain)
    }
}
