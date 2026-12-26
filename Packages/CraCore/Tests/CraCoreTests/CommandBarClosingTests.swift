import CraCore
import Foundation
import Testing

struct CommandBarClosingTests {
    /// A link opened from another app shows its tab with no click in Cra and no shortcut, so the bar waiting there stayed
    /// open over the new page. The first tab of an empty window and the open tab closing under the bar change the page as well.
    @Test func anotherTabInTheSameSpaceClosesTheBar() {
        let space = UUID(), a = UUID(), b = UUID()
        #expect(CommandBarClosing.closesBar(shownBefore: .init(space: space, tab: a), now: .init(space: space, tab: b)))
        #expect(CommandBarClosing.closesBar(shownBefore: .init(space: space, tab: nil), now: .init(space: space, tab: b)))
        #expect(CommandBarClosing.closesBar(shownBefore: .init(space: space, tab: a), now: .init(space: space, tab: nil)))
    }

    /// The same tab (a background load, another window's change) and another space, whatever tab is open there, keep it.
    @Test func theSameTabOrAnotherSpaceKeepsTheBar() {
        let home = UUID(), work = UUID(), a = UUID(), b = UUID()
        #expect(!CommandBarClosing.closesBar(shownBefore: .init(space: home, tab: a), now: .init(space: home, tab: a)))
        #expect(!CommandBarClosing.closesBar(shownBefore: .init(space: home, tab: nil), now: .init(space: home, tab: nil)))
        #expect(!CommandBarClosing.closesBar(shownBefore: .init(space: home, tab: a), now: .init(space: work, tab: b)))
        #expect(!CommandBarClosing.closesBar(shownBefore: .init(space: home, tab: a), now: .init(space: work, tab: nil)))
        // A favorite the profile's spaces share.
        #expect(!CommandBarClosing.closesBar(shownBefore: .init(space: home, tab: a), now: .init(space: work, tab: a)))
    }

    /// GitHub #429: ⌘L in window 1, then a click in window 2. The bar lost the keys to window 2 and
    /// closed, and closing gave them back to window 1 in the middle of window 2 taking them: typing and
    /// paste went to window 1's page until Cra was left and reopened. Arc leaves them with window 2.
    @Test(.bug("https://github.com/crabrowser/cra/issues/429"))
    func anotherWindowKeepsTheKeysItTook() {
        #expect(!CommandBarClosing.lostKeys(to: .otherWindow).barsWindowTakesKeys)
    }

    /// GitHub #551: ⌘T, some typing, another app and back: the bar was gone with what was typed.
    /// Arc 1.173.1 (measured 18 Nov 2026) keeps it open, its text kept and its field focused again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/551"))
    func leavingCraKeepsTheBarOpen() {
        #expect(!CommandBarClosing.closesBar(lostKeysTo: .none))
    }

    /// GitHub #1427: after ⌘Tab away and back the bar was still open and its field took the keys, where the report
    /// said Arc's field isn't focused. Arc 1.176.1 (measured 9 Dec 2026, offline, with real keys: ⌘T, "abc", ⌘Tab to
    /// another app and back, "x") keeps the bar open with its field focused, and the "x" goes into it ("abcx"). So
    /// leaving Cra neither closes the bar nor sends the keys anywhere else when Cra comes back.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1427"))
    func comingBackFromAnotherAppGivesTheBarItsKeys() {
        #expect(!CommandBarClosing.closesBar(lostKeysTo: .none), "the bar stays open")
        #expect(CommandBarClosing.lostKeys(to: .none).barsWindowTakesKeys, "and its window takes the keys back")
    }

    /// ⌘T, then ⌘Tab to another app within the grace (zaguiini, #1427): the bar's panel doesn't take the keys back
    /// from that app, or what's typed there went into Cra's bar. A page made behind the bar while Cra stays in front
    /// still gives them back, as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1427"))
    func leavingCraRightAfterOpeningLeavesTheKeysWithTheOtherApp() {
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: false, craActive: false))
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.01, byClick: false, craActive: false))
        #expect(CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: false, craActive: true))
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: true, craActive: true))
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.7, byClick: false, craActive: true))
    }

    /// Victor, 5 Dec 2026: with the home page's search open, another app and back put the bar's panel up in the screen's
    /// bottom left on every return. That bar is the page's own field and has no panel: the field takes the keys again.
    @Test func comingBackGivesTheHomePagesSearchItsFieldNotAPanel() {
        #expect(CommandBarClosing.keysOnCraBack(barInPage: true) == .pageField)
        #expect(CommandBarClosing.keysOnCraBack(barInPage: false) == .panel)
    }

    /// Cra came forward for a link with a bar open in its window on another desktop: the bar's panel took the keys from
    /// the window on the desktop in front, and macOS went to the bar's desktop, where the link then opened.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1930"))
    func aBarOnAnotherDesktopWaitsWhileACraWindowShowsHere() {
        #expect(CommandBarClosing.keysOnCraBack(barInPage: false, barsWindowShowsOrHasKeys: false, otherWindowShows: true) == .waits)
        // Its own desktop is in front, or its window took the keys (macOS goes there): the bar has them again (#551).
        #expect(CommandBarClosing.keysOnCraBack(barInPage: false, barsWindowShowsOrHasKeys: true, otherWindowShows: true) == .panel)
        #expect(CommandBarClosing.keysOnCraBack(barInPage: false, barsWindowShowsOrHasKeys: true, otherWindowShows: false) == .panel)
        // No Cra window on this desktop: macOS goes to the bar's window anyway.
        #expect(CommandBarClosing.keysOnCraBack(barInPage: false, barsWindowShowsOrHasKeys: false, otherWindowShows: false) == .panel)
        // The home page's field takes no window's keys, so it never moves the desktop.
        #expect(CommandBarClosing.keysOnCraBack(barInPage: true, barsWindowShowsOrHasKeys: false, otherWindowShows: true) == .pageField)
    }

    /// The bar open, then a clipboard history opened by its own hotkey (softwarefollower, #2793, Tinycast): its panel takes
    /// the keyboard while Cra stays the active app, and AppKit still names Cra's window as the key one. The bar took that
    /// for a click on its own window and closed, with nothing left to paste into.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2793"))
    func anotherAppsPanelKeepsTheBarOpen() {
        #expect(CommandBarClosing.otherAppsPanelHasKeys(craActive: true, keyWindowHasKeys: false))
        #expect(!CommandBarClosing.closesBar(lostKeysTo: .otherAppsPanel))
        // Cra's own window has them, or nothing has yet, or another app is in front (#551).
        #expect(!CommandBarClosing.otherAppsPanelHasKeys(craActive: true, keyWindowHasKeys: true))
        #expect(!CommandBarClosing.otherAppsPanelHasKeys(craActive: true, keyWindowHasKeys: nil))
        #expect(!CommandBarClosing.otherAppsPanelHasKeys(craActive: false, keyWindowHasKeys: false))
    }

    /// The same right after ⌘T: the bar, still in its grace, doesn't take the keyboard from the panel, which would close it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2793"))
    func anotherAppsPanelKeepsTheKeysRightAfterOpening() {
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: false, craActive: true, otherAppsPanel: true))
        #expect(CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: false, craActive: true, otherAppsPanel: false))
    }

    /// A click on the bar's window or another Cra window still closes it.
    @Test func aClickInCraClosesTheBar() {
        #expect(CommandBarClosing.closesBar(lostKeysTo: .barsWindow))
        #expect(CommandBarClosing.closesBar(lostKeysTo: .otherWindow))
    }

    /// A pick or Escape hands the keys back to the window's page, as before.
    @Test func closedByTheBarFocusesItsWindow() {
        #expect(CommandBarClosing.byBar.barsWindowTakesKeys)
    }

    /// A click on the bar's own window (its page, sidebar or Peek) closes the bar and keeps the page
    /// focused; leaving Cra leaves the window ready for the keys when Cra comes back.
    @Test func ownWindowOrNoWindowTakesThemBack() {
        #expect(CommandBarClosing.lostKeys(to: .barsWindow).barsWindowTakesKeys)
        #expect(CommandBarClosing.lostKeys(to: .none).barsWindowTakesKeys)
    }

    /// GitHub #807: a click outside the bar in the first 0.6 s after ⌘T didn't close it. The bar took the
    /// keys back from anything in that time, meant for the page a new tab makes taking them on its own.
    /// A click is the person's: it closes the bar whenever it comes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/807"))
    func aClickRightAfterOpeningClosesTheBar() {
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: true))
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.59, byClick: true))
        // The page taking them while the bar opens (no click): the bar takes them back, as before.
        #expect(CommandBarClosing.takesKeysBack(secondsOpen: 0.2, byClick: false))
        #expect(!CommandBarClosing.takesKeysBack(secondsOpen: 0.7, byClick: false))
    }
}
