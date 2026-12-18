import Testing
@testable import CraCore

/// Arc's two-step hover reveal on the URL field and the line above Today (#1748).
@Suite struct SidebarHoverRevealTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1748"))
    func coverGoesOnAtOnceAndButtonsFadeInOverIt() {
        var r = SidebarHoverReveal()
        #expect(!r.covered && !r.buttonsOpaque)
        r.show(true)
        #expect(r.phase == .shown)
        #expect(r.covered && r.buttonsOpaque)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1748"))
    func coverStaysOnUntilTheButtonsHaveFadedOut() {
        var r = SidebarHoverReveal(shown: true)
        r.show(false)
        // Arc: the words and buttons fade out first; the line and the address stay cut while they do.
        #expect(r.phase == .leaving)
        #expect(r.covered && !r.buttonsOpaque)
        r.fadedOut()
        #expect(r.phase == .hidden && !r.covered)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1748"))
    func comingBackWhileTheyLeaveKeepsTheCover() {
        var r = SidebarHoverReveal(shown: true)
        r.show(false)
        r.show(true)
        // The fade out that was cut short ends later: it must not take the cover off buttons that are back.
        r.fadedOut()
        #expect(r.phase == .shown && r.covered && r.buttonsOpaque)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1748"))
    func hidingWhenNothingIsOutChangesNothing() {
        var r = SidebarHoverReveal()
        r.show(false)
        r.fadedOut()
        #expect(r.phase == .hidden)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1748"))
    func bothPlacesFadeTogether() {
        // One duration for the URL field's buttons and the line's words, so they come and go as one (Arc 1.177:
        // about 0.14 s and 0.11 s, within a frame of each other at the reporter's capture rate).
        #expect(SidebarHoverReveal.fade == SidebarHoverTiming.control)
        #expect(SidebarHoverReveal.fade >= 0.1 && SidebarHoverReveal.fade <= 0.16)
    }
}
