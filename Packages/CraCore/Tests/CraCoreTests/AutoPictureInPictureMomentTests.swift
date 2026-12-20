import CraCore
import Foundation
import Testing

struct AutoPictureInPictureMomentTests {
    @MainActor
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1044"))
    func anAgentAttachedToACallRespectsItsVisibilityWhileAway() {
        let focus = MCPPageFocus()
        #expect(!focus.emulated)
        focus.attached = true
        #expect(focus.emulated)
        focus.callLeftForPictureInPicture = true
        #expect(!focus.emulated)
        focus.attached = false
        focus.attached = true
        #expect(!focus.emulated, "attaching while the call is away keeps its real visibility")
        focus.callLeftForPictureInPicture = false
        #expect(focus.emulated, "returning to the call restores the agent's focus")
        focus.callLeftForPictureInPicture = true
        focus.attached = false
        focus.callLeftForPictureInPicture = false
        #expect(!focus.emulated, "disconnecting while away cannot leave a tab with synthetic focus")
    }

    /// Arc opens the automatic Picture in Picture on a tab switch, not on a space switch (#703).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/703"))
    func aTabSwitchOpensItAndASpaceSwitchDoesNot() {
        let home = UUID(), work = UUID()
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: home, to: home), "another tab in the same space")
        #expect(!AutoPictureInPictureMoment.opensOnLeaving(from: home, to: work), "another space")
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: nil, to: home), "the window's first pages")
    }

    /// Settings' "Also when you switch to another space" (#1044, not in Arc): a space switch opens it too; off, as Arc
    /// (#703) and as files from before the switch load.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1044"))
    func aSpaceSwitchOpensItWhenAskedTo() {
        let home = UUID(), work = UUID()
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: home, to: work, alsoOnSpaceSwitch: true))
        #expect(!AutoPictureInPictureMoment.opensOnLeaving(from: home, to: work, alsoOnSpaceSwitch: false), "off: Arc's way")
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: home, to: home, alsoOnSpaceSwitch: false), "a tab switch, either way")
        #expect(!AppSettings().autoPictureInPictureOnSpaceSwitch, "off by default")
        let old = try! JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.autoPictureInPictureOnSpaceSwitch, "an older settings file keeps Arc's way")
    }

    /// #1052: YouTube playing, another tab opens its Picture in Picture, another space doesn't. That is Arc's way (#703),
    /// so it stays the default; the switch from #1044 makes the space switch open it too, as the reporter expected.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1052"))
    func aSpaceSwitchFollowsTheSettingAndATabSwitchAlwaysOpensIt() {
        let youtube = UUID(), other = UUID()
        let settings = AppSettings()
        #expect(settings.autoPictureInPicture, "automatic Picture in Picture is on")
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: youtube, to: youtube,
                                                           alsoOnSpaceSwitch: settings.autoPictureInPictureOnSpaceSwitch), "another tab")
        #expect(!AutoPictureInPictureMoment.opensOnLeaving(from: youtube, to: other,
                                                            alsoOnSpaceSwitch: settings.autoPictureInPictureOnSpaceSwitch), "another space, by default: Arc's way")
        var on = settings
        on.autoPictureInPictureOnSpaceSwitch = true
        #expect(AutoPictureInPictureMoment.opensOnLeaving(from: youtube, to: other,
                                                           alsoOnSpaceSwitch: on.autoPictureInPictureOnSpaceSwitch), "another space, with the switch on")
    }

    /// #1044 (0.1.64): Meet in Work, a switch to Personal opened no window when a video of Personal was in Picture in
    /// Picture: Chrome opens a call's window only when none is up, and Cra asked before the video had gone home. The
    /// call waits for that window to close; a video tab left, or a call with nothing coming home, goes at once.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1044"))
    func aCallWaitsForAVideoComingHomeToCloseItsWindow() {
        #expect(AutoPictureInPictureMoment.callWaitsForWindow(isCall: true, videoComesHome: true))
        #expect(!AutoPictureInPictureMoment.callWaitsForWindow(isCall: true, videoComesHome: false), "no window up: asked at once")
        #expect(!AutoPictureInPictureMoment.callWaitsForWindow(isCall: false, videoComesHome: true),
                "a video left: its own request, which replaces the window")
    }

    /// A tab that still says it's in Picture in Picture with no window up has lost its window once the window had
    /// time to come, and leaving it asks for the window again (#2210: Hotstar's next episode closed it unheard).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2210"))
    func aPageInPictureInPictureWithNoWindowUpHasLostIt() {
        let entered = Date(timeIntervalSinceReferenceDate: 1000)
        let later = entered.addingTimeInterval(AutoPictureInPictureMoment.windowGrace)
        #expect(AutoPictureInPictureMoment.lostWindow(inPictureInPictureSince: entered, now: later, windowUp: false))
        #expect(!AutoPictureInPictureMoment.lostWindow(inPictureInPictureSince: entered, now: later, windowUp: true),
                "its window is up")
        #expect(!AutoPictureInPictureMoment.lostWindow(inPictureInPictureSince: entered, now: entered.addingTimeInterval(0.5),
                                                       windowUp: false),
                "just entered: the window is still on its way")
        #expect(!AutoPictureInPictureMoment.lostWindow(inPictureInPictureSince: nil, now: later, windowUp: false),
                "not in Picture in Picture")
    }
}
