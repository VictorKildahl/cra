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

    @Test
    func regularDesktopPiPActivationRequiresAnExplicitLeftClickAndNoAutomaticSpaceSwitch() {
        for prefersSwitch in [nil, true, false] as [Bool?] {
            for fullscreen in [false, true] {
                for left in [false, true] {
                    let blocked = PictureInPictureFront.preventsPiPActivation(
                        hasWindowOnAnotherSpace: true, hasFullscreenWindowOnAnotherSpace: fullscreen,
                        switchesSpaceOnActivation: prefersSwitch, leftButton: left)
                    #expect(blocked == (!left || fullscreen || prefersSwitch != false))
                    var front = PictureInPictureFront()
                    #expect(front.pressed(craActive: false, browserWindowElsewhere: blocked)
                            == (blocked ? .stayBehind : .comeForward))
                    #expect(!front.raisesBrowserWindowComingForward(videoOut: true, pointerDown: false,
                                                                     craWindowOnScreen: false, browserWindowElsewhere: true)
                            || blocked)
                }
            }
        }
        #expect(!PictureInPictureFront.preventsPiPActivation(hasWindowOnAnotherSpace: false,
                                                             hasFullscreenWindowOnAnotherSpace: false,
                                                             switchesSpaceOnActivation: nil, leftButton: true))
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

    /// A link from another app opens in Little Cra on that app's Space, with a video in Picture in Picture and the browser
    /// window in full screen on another Space: the Little Window is Cra's window on screen, so the browser window stays
    /// where it is, and so does the user. Other panels still don't count, nor a Little Window macOS doesn't show here.
    @Test func aLittleWindowOnScreenKeepsTheBrowserWindowOnItsSpace() {
        let little = PictureInPictureFront.isCraWindowOnScreen(shown: true, onActiveSpace: true, takesMain: true, panel: true,
                                                               littleWindow: true, pictureInPicture: false)
        #expect(little)
        #expect(!PictureInPictureFront().raisesBrowserWindowComingForward(videoOut: true, pointerDown: false,
                                                                          craWindowOnScreen: little, browserWindowElsewhere: true))
        // A browser window or Settings, as before.
        #expect(PictureInPictureFront.isCraWindowOnScreen(shown: true, onActiveSpace: true, takesMain: true, panel: false,
                                                          littleWindow: false, pictureInPicture: false))
        // A command bar or a menu, the Picture in Picture window (on every Space).
        #expect(!PictureInPictureFront.isCraWindowOnScreen(shown: true, onActiveSpace: true, takesMain: true, panel: true,
                                                           littleWindow: false, pictureInPicture: false))
        #expect(!PictureInPictureFront.isCraWindowOnScreen(shown: true, onActiveSpace: true, takesMain: true, panel: true,
                                                           littleWindow: false, pictureInPicture: true))
        // A Little Window on another Space, or not shown.
        #expect(!PictureInPictureFront.isCraWindowOnScreen(shown: true, onActiveSpace: false, takesMain: true, panel: true,
                                                           littleWindow: true, pictureInPicture: false))
        #expect(!PictureInPictureFront.isCraWindowOnScreen(shown: false, onActiveSpace: true, takesMain: true, panel: true,
                                                           littleWindow: true, pictureInPicture: false))
        // A Peek never becomes main: it is part of its browser window, which counts on its own.
        #expect(!PictureInPictureFront.isCraWindowOnScreen(shown: true, onActiveSpace: true, takesMain: false, panel: true,
                                                           littleWindow: true, pictureInPicture: false))
    }

    /// Settings open and another app in front: the press brought Cra forward with only its browser windows put behind
    /// that app, and Settings came up over it. Every window of Cra's that app covers stays behind, and goes back in the
    /// backmost first, so they keep their order among themselves.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1411"))
    func everyCoveredWindowStaysBehindNotOnlyTheBrowsers() {
        let browser = own(1), settings = own(2)
        let stack = [onScreen(100, app: 9), onScreen(2), onScreen(1)]
        #expect(PictureInPictureFront.putBehind([browser, settings], stack: stack, pid: 7)
            == [.init(window: 1, anchor: 100), .init(window: 2, anchor: 100)])
        // Another app's window between the two: each goes back behind the one that was over it.
        let apart = [onScreen(100, app: 9), onScreen(2), onScreen(101, app: 8), onScreen(1)]
        #expect(PictureInPictureFront.putBehind([settings, browser], stack: apart, pid: 7)
            == [.init(window: 1, anchor: 101), .init(window: 2, anchor: 100)])
    }

    /// Nothing over them, a child or a sheet (it goes with its window), a window that takes neither the keys nor main
    /// (AppKit doesn't raise it), one not shown, one on another Space (not in the stack): left alone.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1411"))
    func onlyCoveredWindowsAppKitCanRaiseGoBehind() {
        let stack = [onScreen(100, app: 9), onScreen(1), onScreen(2), onScreen(3), onScreen(4)]
        let windows = [own(1, attached: true), own(2, takesKeys: false), own(3, shown: false), own(5)]
        #expect(PictureInPictureFront.putBehind(windows, stack: stack, pid: 7).isEmpty)
        #expect(PictureInPictureFront.putBehind([own(1)], stack: [onScreen(1), onScreen(100, app: 9)], pid: 7).isEmpty)
        // The other app's window beside it, not over it.
        let beside = [onScreen(100, app: 9, at: 2000), onScreen(1)]
        #expect(PictureInPictureFront.putBehind([own(1)], stack: beside, pid: 7).isEmpty)
    }

    /// Settings over the browser window, clear of the other app's window, which covers the browser window only: Settings
    /// goes along, or the browser window would go back over it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1411"))
    func aWindowOverACoveredOneKeepsItsPlaceOverIt() {
        let stack = [onScreen(100, app: 9, at: 600), onScreen(2), onScreen(1, width: 900)]
        #expect(PictureInPictureFront.putBehind([own(1), own(2)], stack: stack, pid: 7)
            == [.init(window: 1, anchor: 100), .init(window: 2, anchor: 100)])
        // In front of the other app's window it stays: it was never behind that app.
        let above = [onScreen(2), onScreen(100, app: 9, at: 600), onScreen(1, width: 900)]
        #expect(PictureInPictureFront.putBehind([own(1), own(2)], stack: above, pid: 7) == [.init(window: 1, anchor: 100)])
    }

    /// One app's window covers the browser window only, and another behind it only the part of Settings that sticks out
    /// past the browser window: each behind its own, the browser window would go back over Settings.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1411"))
    func aLowerWindowNeverGoesBackOverTheOneAboveIt() {
        let stack = [onScreen(100, app: 9, at: -400), onScreen(101, app: 8, at: 600), onScreen(2, at: 200), onScreen(1)]
        #expect(PictureInPictureFront.putBehind([own(1), own(2)], stack: stack, pid: 7)
            == [.init(window: 1, anchor: 101), .init(window: 2, anchor: 101)])
    }

    /// AeroSpace parks the windows of a workspace left in a corner of the display, 1 pt of them showing, where the other
    /// apps' parked windows lie over them. Ordered out, AeroSpace counted Cra's browser window as closed, and ordered back
    /// in it took it for a new window and put it on the workspace in use: a press on the window moved Cra's browser
    /// window there. A window off every display but a sliver can't come up over the app in use, so it stays where it is.
    @Test func aWindowParkedOffTheDisplaysStaysWhereItIs() {
        let display = CGRect(x: 0, y: 0, width: 2064, height: 1347)
        // Measured with AeroSpace 0.21.3 (#1300): Cra's parked window, and another app's parked over it.
        let parked = StackedWindow(number: 1, pid: 7, bounds: CGRect(x: 2063, y: 1315, width: 1532, height: 1292))
        let otherParked = StackedWindow(number: 100, pid: 9, bounds: CGRect(x: 2063, y: 1315, width: 1200, height: 900))
        let inUse = StackedWindow(number: 101, pid: 8, bounds: display)
        #expect(PictureInPictureFront.putBehind([own(1)], stack: [inUse, otherParked, parked], pid: 7, displays: [display]).isEmpty)
        // Without the displays, all of it counts, as before.
        #expect(PictureInPictureFront.putBehind([own(1)], stack: [inUse, otherParked, parked], pid: 7)
            == [.init(window: 1, anchor: 100)])
        // On the display and covered, a window still goes behind, with the parked one left where it is.
        let covered = StackedWindow(number: 2, pid: 7, bounds: CGRect(x: 100, y: 100, width: 800, height: 600))
        #expect(PictureInPictureFront.putBehind([own(1), own(2)], stack: [inUse, otherParked, covered, parked], pid: 7,
                                                displays: [display]) == [.init(window: 2, anchor: 101)])
    }

    /// AeroSpace follows the focused window of the app that comes forward: on a press, that was the browser window on
    /// another workspace, and the user was taken there. While Cra comes forward for the window, the window is the
    /// focused one; once the activation has landed, the user is in Cra, or Cra went behind, AppKit's answer holds again,
    /// so a browser window focused after that (by a window manager's command) is the focused one.
    @Test func whileComingForwardForTheWindowItIsTheFocusedWindow() {
        var front = PictureInPictureFront()
        #expect(!front.reportsWindowAsFocused)
        #expect(front.pressed(craActive: false) == .comeForward)
        #expect(front.reportsWindowAsFocused)
        front.landed()
        #expect(!front.reportsWindowAsFocused)
        #expect(front.inFrontForWindow)
        front.craUsed()
        _ = front.pressed(craActive: false)
        front.craUsed()
        #expect(!front.reportsWindowAsFocused)
        _ = front.pressed(craActive: false)
        front.craLeft()
        #expect(!front.reportsWindowAsFocused)
        // Cra stays behind (#1275) or is in front already (#886): AppKit's answer.
        #expect(front.pressed(craActive: false, browserWindowElsewhere: true) == .stayBehind)
        #expect(!front.reportsWindowAsFocused)
        #expect(front.pressed(craActive: true) == .none)
        #expect(!front.reportsWindowAsFocused)
    }

    private func own(_ number: Int, shown: Bool = true, attached: Bool = false, takesKeys: Bool = true) -> PictureInPictureFront.OwnWindow {
        .init(number: number, shown: shown, attached: attached, takesKeys: takesKeys)
    }

    /// A window in the window server's list: Cra's (pid 7) unless `app` says another's.
    private func onScreen(_ number: Int, app: Int32 = 7, at x: CGFloat = 0, width: CGFloat = 500) -> StackedWindow {
        StackedWindow(number: number, pid: app, bounds: CGRect(x: x, y: 0, width: width, height: 500))
    }
}
