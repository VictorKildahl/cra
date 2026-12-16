import CraCore
import Foundation
import Testing

/// Settings ▸ Advanced ▸ "Full-screen videos in their own Space" (Discord #ideas, 9 Dec 2026, not in Arc).
struct FullscreenVideoSpacesTests {
    private let video = UUID(), other = UUID()

    @Test func offTheWindowGoesFullScreenAsInArc() {
        var s = FullscreenVideoSpaces()
        #expect(s.page(video, fullscreen: true, setting: false, movable: true, closing: false) == .window)
        #expect(!s.contains(video))
        #expect(s.page(video, fullscreen: false, setting: false, movable: true, closing: false) == .window)
    }

    @Test func onTheVideoGetsItsOwnSpaceAndComesBack() {
        var s = FullscreenVideoSpaces()
        #expect(s.page(video, fullscreen: true, setting: true, movable: true, closing: false) == .open)
        #expect(s.contains(video))
        // Chromium can say it again (a resize, a second requestFullscreen on the same page): one Space.
        #expect(s.page(video, fullscreen: true, setting: true, movable: true, closing: false) == .stay)
        // Esc or the player's button.
        #expect(s.page(video, fullscreen: false, setting: true, movable: true, closing: false) == .close)
        #expect(!s.contains(video))
        #expect(s.page(video, fullscreen: false, setting: true, movable: true, closing: false) == .window,
                "a page already home leaves nothing more to close")
    }

    @Test func turnedOffWhileAVideoIsAwayItStillComesHome() {
        var s = FullscreenVideoSpaces()
        _ = s.page(video, fullscreen: true, setting: true, movable: true, closing: false)
        #expect(s.page(video, fullscreen: false, setting: false, movable: true, closing: false) == .close)
    }

    @Test func aPageCraCannotMoveTakesTheWindow() {
        // A Safari-engine page (WebKit's own full-screen window) or CEF's Chrome-style page window.
        var s = FullscreenVideoSpaces()
        #expect(s.page(video, fullscreen: true, setting: true, movable: false, closing: false) == .window)
        #expect(!s.contains(video))
    }

    @Test func aClosingWindowOpensNoSpace() {
        var s = FullscreenVideoSpaces()
        #expect(s.page(video, fullscreen: true, setting: true, movable: true, closing: true) == .window)
    }

    @Test func eachVideoHasASpaceOfItsOwn() {
        var s = FullscreenVideoSpaces()
        #expect(s.page(video, fullscreen: true, setting: true, movable: true, closing: false) == .open)
        #expect(s.page(other, fullscreen: true, setting: true, movable: true, closing: false) == .open)
        #expect(s.tabs == [video, other])
        #expect(s.page(other, fullscreen: false, setting: true, movable: true, closing: false) == .close)
        #expect(s.tabs == [video])
    }

    @Test func leavingTheSpaceAnotherWayTakesThePageOutOnce() {
        // The Space's green button, ⌃⌘F or Mission Control: the page leaves its full screen too.
        var s = FullscreenVideoSpaces()
        _ = s.page(video, fullscreen: true, setting: true, movable: true, closing: false)
        let first = s.spaceLeft(video), second = s.spaceLeft(video)
        #expect(first)
        #expect(!second, "the window closing after it says nothing more")
        // Chromium's word that the page left comes after: nothing left to close.
        #expect(s.page(video, fullscreen: false, setting: true, movable: true, closing: false) == .window)
    }

    @Test func aTabLeftKeepsItsVideoInItsSpace() {
        var s = FullscreenVideoSpaces()
        _ = s.page(video, fullscreen: true, setting: true, movable: true, closing: false)
        #expect(s.keepsPage(whenLeaving: video))
        #expect(!s.keepsPage(whenLeaving: other), "a page full screen in the window still leaves it with its tab (#636)")
    }

    @Test func theTabComesForwardOnlyWhenTheUserWasInTheSpace() {
        #expect(FullscreenVideoSpaces.showsTab(afterClosing: true))
        #expect(!FullscreenVideoSpaces.showsTab(afterClosing: false))
    }

    @Test func theBrowserWindowGoesBackToTheTabShownBefore() {
        var s = FullscreenVideoSpaces()
        _ = s.page(video, fullscreen: true, setting: true, movable: true, closing: false)
        let older = UUID()
        #expect(s.tabShown(whileAway: video, recent: [video, other, older], inSplit: false) == other,
                "a swipe back lands on the tab the user was on, not on the video's card")
        #expect(s.tabShown(whileAway: video, recent: [video], inSplit: false) == nil,
                "no other tab shown this session: the video's card stays")
    }

    @Test func aTabWhoseVideoIsAwayIsPassedOver() {
        var s = FullscreenVideoSpaces()
        _ = s.page(other, fullscreen: true, setting: true, movable: true, closing: false)
        _ = s.page(video, fullscreen: true, setting: true, movable: true, closing: false)
        let older = UUID()
        #expect(s.tabShown(whileAway: video, recent: [video, other, older], inSplit: false) == older,
                "the tab before it has its own video in a Space: only a card to show")
        #expect(s.tabShown(whileAway: video, recent: [video, other], inSplit: false) == nil)
    }

    @Test func aSplitKeepsItsOtherPanes() {
        var s = FullscreenVideoSpaces()
        _ = s.page(video, fullscreen: true, setting: true, movable: true, closing: false)
        #expect(s.tabShown(whileAway: video, recent: [video, other], inSplit: true) == nil,
                "the split's other panes are still on screen beside the video's card")
    }
}
