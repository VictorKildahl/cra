import Foundation
import CraCore
import Testing

/// A press on Picture in Picture's window with Cra in the background brings Cra forward, as Arc 1.173.1's does, so a
/// pinch after it reaches the window (#741: macOS gives a pinch only to the app in front, and Cra's non-activating
/// window left Cra behind on a click).
struct PictureInPictureFrontTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/741"))
    func aPressWithCraBehindBringsItForward() {
        var front = PictureInPictureFront()
        #expect(front.pressed(craActive: false) == .comeForward)
        #expect(front.inFrontForWindow)
    }

    /// Cra already in front: a press is only a press.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/741"))
    func aPressWithCraInFrontChangesNothing() {
        var front = PictureInPictureFront()
        #expect(front.pressed(craActive: true) == .none)
        #expect(!front.inFrontForWindow)
        #expect(front.browserKeyIsUse)
    }

    /// In front for the window only, a browser window AppKit gives the keyboard isn't the user in it: an automatic
    /// Picture in Picture's video stays out. Once the user uses Cra, or Cra goes behind, it counts again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/741"))
    func theBrowserWindowCountsOnceCraIsUsedOrLeft() {
        var front = PictureInPictureFront()
        _ = front.pressed(craActive: false)
        #expect(!front.browserKeyIsUse)
        front.craUsed()
        #expect(front.browserKeyIsUse)

        var left = PictureInPictureFront()
        _ = left.pressed(craActive: false)
        left.craLeft()
        #expect(left.browserKeyIsUse)
    }

    /// A browser window on another Space (Cra in full screen there, the desktop on screen): coming forward would take
    /// the user to that Space, to the video's tab with the video still out, so the press leaves Cra behind (#1275).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1275"))
    func aPressWithABrowserWindowOnAnotherSpaceLeavesCraBehind() {
        var front = PictureInPictureFront()
        #expect(front.pressed(craActive: false, browserWindowElsewhere: true) == .stayBehind)
        #expect(!front.inFrontForWindow)
        #expect(front.browserKeyIsUse)
        // With Cra already in front there's no Space to jump to: a press is only a press.
        #expect(front.pressed(craActive: true, browserWindowElsewhere: true) == .none)
        // Every browser window on this Space (or none open): forward, as before.
        #expect(front.pressed(craActive: false, browserWindowElsewhere: false) == .comeForward)
    }

    /// ⌘⇥ back to Cra in full screen on another Space with its video in Picture in Picture: the browser window comes
    /// forward (macOS took the window on every Space for Cra's and left the desktop on screen). A press on the Picture
    /// in Picture window, another Cra window on screen, no video out or no window elsewhere: macOS decides, as before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1280"))
    func comingForwardWithTheBrowserWindowOnAnotherSpaceBringsItForward() {
        var front = PictureInPictureFront()
        #expect(front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: false, craWindowOnScreen: false,
                                                       browserWindowElsewhere: true))
        // A press on the window (#1275 keeps Cra behind for it; a WebKit window's press still brings Cra forward).
        #expect(!front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: true, craWindowOnScreen: false,
                                                        browserWindowElsewhere: true))
        #expect(!front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: false, craWindowOnScreen: true,
                                                        browserWindowElsewhere: true))
        #expect(!front.raisesBrowserWindowComingForward(videoOut: false, pointerDown: false, craWindowOnScreen: false,
                                                        browserWindowElsewhere: true))
        #expect(!front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: false, craWindowOnScreen: false,
                                                        browserWindowElsewhere: false))
        // In front for the window only (#741): its browser windows stay where they are.
        #expect(front.pressed(craActive: false) == .comeForward)
        #expect(!front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: false, craWindowOnScreen: false,
                                                        browserWindowElsewhere: true))
        front.craLeft()
        #expect(front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: false, craWindowOnScreen: false,
                                                       browserWindowElsewhere: true))
    }
}
