import CoreGraphics
import CraCore
import Foundation
import Testing

/// #607: a Little Window opened from another app leaves the browser window behind that app's
/// windows, as Arc's Little Arc does, on whichever display each is.
struct LittleWindowRaiseTests {
    static let cra: Int32 = 900, slack: Int32 = 501, mail: Int32 = 502
    // Two displays side by side: the browser window on the left one, the Little Window on the right.
    static let left = CGRect(x: 100, y: 100, width: 1200, height: 800)
    static let right = CGRect(x: 2000, y: 200, width: 900, height: 700)

    static func browser(_ n: Int = 10) -> StackedWindow { StackedWindow(number: n, pid: cra, bounds: left) }
    static func little() -> StackedWindow { StackedWindow(number: 20, pid: cra, bounds: right) }
    static func slackOverBrowser() -> StackedWindow { StackedWindow(number: 30, pid: slack, bounds: left.insetBy(dx: 50, dy: 50)) }

    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func theBrowserWindowGoesBackBehindTheAppTheLinkCameFrom() {
        // Before: Slack over the browser window on the left display.
        let before = [Self.slackOverBrowser(), Self.browser()]
        let anchor = LittleWindowRaise.anchor(for: 10, in: before, pid: Self.cra)
        #expect(anchor == 30)
        #expect(LittleWindowRaise.othersOver(10, in: before, pid: Self.cra) == 1)
        // After: the Little Window on the right, and the browser window risen over Slack. It goes back behind Slack.
        let after = [Self.little(), Self.browser(), Self.slackOverBrowser()]
        #expect(LittleWindowRaise.othersOver(10, in: after, pid: Self.cra) == 0)
        #expect(LittleWindowRaise.goesBack(10, behind: 30, in: after))
        // Also while the window server's list doesn't show the raise yet: ordered behind Slack, it stays where it was.
        #expect(LittleWindowRaise.goesBack(10, behind: 30, in: [Self.little(), Self.slackOverBrowser(), Self.browser()]))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func itGoesBackBehindTheNearestWindowOverIt() {
        // Mail over Slack over the browser window: it goes back just behind Slack, the window in front of it.
        let mailWindow = StackedWindow(number: 31, pid: Self.mail, bounds: Self.left)
        #expect(LittleWindowRaise.anchor(for: 10, in: [mailWindow, Self.slackOverBrowser(), Self.browser()], pid: Self.cra) == 30)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func itGoesBackAsTheLinkArrivesThoughItIsKeyFromCraComingForward() {
        // Cra coming forward gives the browser window the keys back: it goes back as the link arrives, before the
        // Little Window has had them. Skipping key windows left it in front until the Little Window had grown in.
        let after = [Self.browser(), Self.slackOverBrowser()]
        #expect(LittleWindowRaise.goesBack(10, behind: 30, in: after, isKey: true, clickedIfKey: false))
        // Once the Little Window has had the keys, a key browser window was clicked: it is in use and stays in front.
        #expect(!LittleWindowRaise.goesBack(10, behind: 30, in: after, isKey: true, clickedIfKey: true))
        #expect(LittleWindowRaise.goesBack(10, behind: 30, in: after, isKey: false, clickedIfKey: true))
    }

    /// The activation event's flags as macOS 27 gave them: Cra knows a link is coming before it arrives, and its browser
    /// window never shows in front. Another app's activate and a reopen (the Dock) still raise it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func aLinkIsKnownFromTheActivationBeforeItArrives() {
        #expect(LittleWindowRaise.comesForwardForLink(activationFlags: 0x440))
        #expect(!LittleWindowRaise.comesForwardForLink(activationFlags: 0x40))
        #expect(!LittleWindowRaise.comesForwardForLink(activationFlags: 0))
    }

    /// Stage Manager on macOS 27.0.1 (25 Dec 2026, a 1024 × 768 display): the other app's window in the middle, and in the
    /// strip Cra's own window as a thumbnail, under WindowManager's picture of it and the app's icon.
    static let windowManager: Int32 = 512
    static let thumbnail = CGRect(x: 16, y: 351, width: 79, height: 96)
    static let realSizes = [10: CGSize(width: 904, height: 586)]
    static func stage(other: CGRect = CGRect(x: 60, y: 59, width: 904, height: 589), otherInFront: Bool = false,
                      thumbnail: CGRect = thumbnail) -> [StackedWindow] {
        let app = StackedWindow(number: 30, pid: slack, bounds: other)
        let strip = [StackedWindow(number: 40, pid: windowManager, bounds: CGRect(x: -7, y: 403, width: 66, height: 82)),
                     StackedWindow(number: 41, pid: windowManager, bounds: thumbnail),
                     StackedWindow(number: 10, pid: cra, bounds: thumbnail)]
        return otherInFront ? [app] + strip : strip + [app]
    }

    /// A click on Cra in Stage Manager's strip carries the link's flag too. Cra put the window behind for a link, so it
    /// flew back into the strip and came out again a quarter of a second later.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2596"), .bug("https://github.com/crabrowser/cra/issues/2808"))
    func aClickInStageManagersStripIsNoLink() {
        for otherInFront in [false, true] {
            let stack = Self.stage(otherInFront: otherInFront)
            // On the thumbnail, and on the icon below it.
            #expect(LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 40, y: 380), stack: stack, realSizes: Self.realSizes, pid: Self.cra))
            #expect(LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 10, y: 470), stack: stack, realSizes: Self.realSizes, pid: Self.cra))
        }
    }

    /// The three clicks measured, as Cra began to come forward: the thumbnail grown under the pointer, at rest, and in a
    /// strip that slid out from the display's edge and moved the app on the stage aside.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2596"), arguments: [
        (CGPoint(x: 55, y: 399), CGRect(x: 10, y: 345, width: 89, height: 108), CGFloat(60)),
        (CGPoint(x: 55, y: 399), CGRect(x: 16, y: 351, width: 79, height: 96), CGFloat(60)),
        (CGPoint(x: 90, y: 389), CGRect(x: 17, y: 342, width: 146, height: 95), CGFloat(244)),
    ])
    func theClicksMeasuredInTheStripAreNoLink(pointer: CGPoint, thumbnail: CGRect, stageX: CGFloat) {
        let stack = Self.stage(other: CGRect(x: stageX, y: 59, width: 904, height: 589), otherInFront: true, thumbnail: thumbnail)
        #expect(LittleWindowRaise.pickedInStageManager(pointer: pointer, stack: stack, realSizes: Self.realSizes, pid: Self.cra))
    }

    /// #2701 (macOS 27.2.1): the first click on Cra in the strip swung its window out and put it back behind Chrome, which
    /// fills the stage and lies over most of the strip. Read off the reporter's recording, 1920 x 1080: the pointer is on the
    /// part of the thumbnail left of Chrome. The same click a little to the right is in Chrome, where it can be a link's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2701"))
    func aClickOnTheStripsVisibleEdgeBesideALargeWindowIsNoLink() {
        let real = [10: CGSize(width: 1636, height: 1040)]
        let stack = [StackedWindow(number: 30, pid: Self.slack, bounds: CGRect(x: 82, y: 0, width: 1790, height: 1010)),
                     StackedWindow(number: 10, pid: Self.cra, bounds: CGRect(x: 8, y: 705, width: 225, height: 200))]
        #expect(LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 57, y: 835), stack: stack, realSizes: real, pid: Self.cra))
        #expect(!LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 120, y: 835), stack: stack, realSizes: real, pid: Self.cra))
    }

    /// A link clicked in the app on the stage: the pointer is in that app's window, also where it lies over the strip.
    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func aLinkClickedWithStageManagerOnIsStillALink() {
        #expect(!LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 500, y: 400), stack: Self.stage(), realSizes: Self.realSizes, pid: Self.cra))
        #expect(!LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 80, y: 380), stack: Self.stage(otherInFront: true),
                                                        realSizes: Self.realSizes, pid: Self.cra))
        // Without Stage Manager Cra's window has its own size, and the pointer can be over a part of it that shows.
        let behind = [StackedWindow(number: 30, pid: Self.slack, bounds: CGRect(x: 400, y: 59, width: 600, height: 589)),
                      StackedWindow(number: 10, pid: Self.cra, bounds: CGRect(x: 60, y: 59, width: 904, height: 586))]
        #expect(!LittleWindowRaise.pickedInStageManager(pointer: CGPoint(x: 100, y: 100), stack: behind, realSizes: Self.realSizes, pid: Self.cra))
    }

    /// Mission Control's pick carries the same flag as a link; the window the user picked stays in front.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2596"))
    func aWindowPickedInMissionControlIsNoLink() {
        #expect(!LittleWindowRaise.staysBehindForLink(activationFlags: 0x440, missionControl: true))
        #expect(LittleWindowRaise.staysBehindForLink(activationFlags: 0x440, missionControl: false))
        #expect(!LittleWindowRaise.staysBehindForLink(activationFlags: 0x40, missionControl: false))
    }

    /// Cra in the menu bar, its window left behind the other app: the activation said a link was coming and none came.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2596"))
    func theWindowPutBehindComesBackWhenNoLinkFollows() {
        #expect(LittleWindowRaise.comesBackWithoutLink(craActive: true, window: 10, putBehind: [11, 10]))
        // The user is in another app again, or in a window that was never put behind.
        #expect(!LittleWindowRaise.comesBackWithoutLink(craActive: false, window: 10, putBehind: [11, 10]))
        #expect(!LittleWindowRaise.comesBackWithoutLink(craActive: true, window: 12, putBehind: [11, 10]))
        #expect(!LittleWindowRaise.comesBackWithoutLink(craActive: true, window: nil, putBehind: [11, 10]))
        // Longer than a link takes to arrive (54 ms at most, measured), short enough not to be waited for.
        #expect((0.1...0.5).contains(LittleWindowRaise.linkWait))
    }

    /// Two Little Windows on two displays, the laptop's behind another app. A pick in Mission Control raises only the
    /// window picked and gives it the keyboard (7 of 7 real picks, macOS 26.7, 24 Dec 2026), so when no link follows,
    /// that one comes back in front and Cra's others stay behind the app they were behind.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2596"))
    func ofTwoLittleWindowsOnlyTheOnePickedComesBack() {
        let laptop = 20, monitor = 21, browser = 10
        let onMonitor = StackedWindow(number: monitor, pid: Self.cra, bounds: Self.right)
        let onLaptop = StackedWindow(number: laptop, pid: Self.cra, bounds: Self.left.insetBy(dx: 200, dy: 100))
        let own = [browser, monitor, laptop].map {
            PictureInPictureFront.OwnWindow(number: $0, shown: true, attached: false, takesKeys: true)
        }
        let stack = [Self.slackOverBrowser(), onMonitor, onLaptop, Self.browser()]
        let behind = PictureInPictureFront.putBehind(own, stack: stack, pid: Self.cra).map(\.window)
        #expect(Set(behind) == [laptop, browser], "nothing covers the one on the monitor")
        #expect(LittleWindowRaise.comesBackWithoutLink(craActive: true, window: laptop, putBehind: behind))
        #expect(!LittleWindowRaise.comesBackWithoutLink(craActive: true, window: monitor, putBehind: behind),
                "the monitor's picked: the laptop's stays behind the other app")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func onlyOtherAppsNormalWindowsOverItCount() {
        let elsewhere = StackedWindow(number: 32, pid: Self.slack, bounds: Self.right)        // on the other display
        let menuBar = StackedWindow(number: 33, pid: Self.mail, layer: 25, bounds: Self.left) // a status item, a floating panel
        let ownPanel = StackedWindow(number: 34, pid: Self.cra, bounds: Self.left)            // Cra's own
        let stack = [elsewhere, menuBar, ownPanel, Self.browser()]
        #expect(LittleWindowRaise.anchor(for: 10, in: stack, pid: Self.cra) == nil)
        #expect(LittleWindowRaise.othersOver(10, in: stack, pid: Self.cra) == 0)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func nothingMovesWhenTheBrowserWindowWasInFrontOrTheOtherWindowWent() {
        // In front already: nothing to go back behind.
        #expect(LittleWindowRaise.anchor(for: 10, in: [Self.browser(), Self.slackOverBrowser()], pid: Self.cra) == nil)
        // Slack's window closed (or went to another Space) while the Little Window came up.
        #expect(!LittleWindowRaise.goesBack(10, behind: 30, in: [Self.little(), Self.browser()]))
        // The browser window itself went (closed, minimized).
        #expect(!LittleWindowRaise.goesBack(10, behind: 30, in: [Self.little(), Self.slackOverBrowser()]))
        #expect(LittleWindowRaise.anchor(for: 99, in: [Self.slackOverBrowser()], pid: Self.cra) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/607"))
    func readsTheWindowServersList() {
        let info: [[String: Any]] = [
            [kCGWindowNumber as String: 30, kCGWindowOwnerPID as String: Self.slack, kCGWindowLayer as String: 0,
             kCGWindowBounds as String: CGRect(x: 150, y: 150, width: 400, height: 300).dictionaryRepresentation],
            [kCGWindowNumber as String: 40, kCGWindowOwnerPID as String: Self.mail],   // no bounds: left out
            [kCGWindowNumber as String: 10, kCGWindowOwnerPID as String: Self.cra, kCGWindowLayer as String: 0,
             kCGWindowBounds as String: Self.left.dictionaryRepresentation],
        ]
        let stack = StackedWindow.stack(from: info)
        #expect(stack.map(\.number) == [30, 10])
        #expect(stack.first?.bounds == CGRect(x: 150, y: 150, width: 400, height: 300))
        #expect(LittleWindowRaise.othersOver(10, in: info, pid: Self.cra) == 1)
    }

    /// The floating sidebar's panels take their window to the front only from the window in use with nothing of another
    /// app's over it: a press on Picture in Picture leaves the browser window key behind the other app's window (#1909).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1909"))
    func sidebarPanelsGoToTheFrontOnlyFromAWindowInFront() {
        #expect(LittleWindowRaise.sidebarPanelsToFront(windowInUse: true, othersOver: 0))
        #expect(!LittleWindowRaise.sidebarPanelsToFront(windowInUse: true, othersOver: 1))
        #expect(!LittleWindowRaise.sidebarPanelsToFront(windowInUse: false, othersOver: 0))
        #expect(!LittleWindowRaise.sidebarPanelsToFront(windowInUse: false, othersOver: 2))
    }
}
