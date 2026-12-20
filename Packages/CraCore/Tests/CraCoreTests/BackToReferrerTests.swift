import CraCore
import Foundation
import Testing

/// Back on a tab a link opened (GitHub #273, Arc's canNavigateBack and navigateBackToReferrer).
struct BackToReferrerTests {
    private let tab = UUID(), source = UUID()

    /// The reporter's case: a link opened a tab, Back on it closes it and shows the tab it came from.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/273"))
    func backOnTheFirstPageReturnsToTheTabTheLinkCameFrom() {
        #expect(BackToReferrer.step(canGoBack: false, tab: tab, referrer: source, inSplit: false, pinned: false) == .close(returnTo: source))
        #expect(BackToReferrer.canNavigateBack(canGoBack: false, tab: tab, referrer: source, inSplit: false, pinned: false))
    }

    /// Pages the tab went on to come first: Back walks them, as before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/273"))
    func theTabsOwnHistoryComesFirst() {
        #expect(BackToReferrer.step(canGoBack: true, tab: tab, referrer: source, inSplit: false, pinned: false) == .history)
        #expect(BackToReferrer.step(canGoBack: true, tab: tab, referrer: nil, inSplit: true, pinned: true) == .history)
    }

    /// Nowhere to return to, or a tab Back shouldn't close: a split's pane, a pinned tab.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/273"))
    func backStaysOffWithNothingToReturnTo() {
        #expect(BackToReferrer.step(canGoBack: false, tab: tab, referrer: nil, inSplit: false, pinned: false) == .none)
        #expect(BackToReferrer.step(canGoBack: false, tab: tab, referrer: tab, inSplit: false, pinned: false) == .none)
        #expect(BackToReferrer.step(canGoBack: false, tab: tab, referrer: source, inSplit: true, pinned: false) == .none)
        #expect(BackToReferrer.step(canGoBack: false, tab: tab, referrer: source, inSplit: false, pinned: true) == .none)
        #expect(!BackToReferrer.canNavigateBack(canGoBack: false, tab: tab, referrer: nil, inSplit: false, pinned: false))
    }
}

/// A two-finger swipe back over the page (GitHub #370): Chromium's history swipe only started
/// when the page had history of its own, so on a tab a link opened the Back button closed the
/// tab and the swipe did nothing. Arc's Chromium asks the app then (canExternallyNavigate), and
/// the swipe does what Back does.
struct SwipeBackTests {
    private let tab = UUID(), source = UUID()

    /// The reporter's case: a link opened a tab; swiping back closes it and shows the tab it came from.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/370"))
    func swipingBackOnALinksTabClosesItLikeBack() {
        #expect(BackToReferrer.swipeBack(pageCanGoBack: false, tab: tab, referrer: source, inSplit: false, pinned: false) == .close(returnTo: source))
        // Pages the tab went on to come first, as for Back.
        #expect(BackToReferrer.swipeBack(pageCanGoBack: true, tab: tab, referrer: source, inSplit: false, pinned: false) == .history)
        // Pinned tabs and split panes keep their own history only: no swipe without it.
        #expect(BackToReferrer.swipeBack(pageCanGoBack: false, tab: tab, referrer: source, inSplit: false, pinned: true) == .none)
        #expect(BackToReferrer.swipeBack(pageCanGoBack: false, tab: tab, referrer: source, inSplit: true, pinned: false) == .none)
        #expect(BackToReferrer.swipeBack(pageCanGoBack: false, tab: tab, referrer: nil, inSplit: false, pinned: false) == .none)
    }
}

/// Back in a Little Window (GitHub #495): Arc closes a Little Arc window when a swipe back (or
/// Back) finds nothing behind its page, as a link's tab closes to the one it came from.
struct LittleWindowBackTests {
    /// The reporter's case: a Little Window on its first page; swiping back closes it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/495"))
    func backOnALittleWindowsFirstPageClosesIt() {
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: false) == .close)
    }

    /// Pages the window went on to come first; no page yet (the bar only) or a Peek: nothing closes.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/495"))
    func historyComesFirstAndNothingElseCloses() {
        #expect(LittleWindowBack.step(pageCanGoBack: true, hasPage: true, peek: false) == .history)
        #expect(LittleWindowBack.step(pageCanGoBack: true, hasPage: true, peek: true) == .history)
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: false, peek: false) == .none)
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: true) == .none)
    }

    /// ⌘[ and the menu's Go Back on a Little Window's first page leave it open, as Arc 1.178's Little Arc does
    /// (its strip shows no arrow there); only the swipe closes it there.
    @Test func commandBackOnAFirstPageLeavesTheWindowOpen() {
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: false, by: .command) == .none)
        #expect(LittleWindowBack.step(pageCanGoBack: true, hasPage: true, peek: false, by: .command) == .history)
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: false, by: .swipe) == .close)
        // A Peek keeps #2062's setting for both: with it on, ⌘[ on its first page closes it as the swipe does.
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: true, peekClosesOnBack: true, by: .command) == .close)
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: true, peekClosesOnBack: false, by: .command) == .none)
    }

    /// A Peek on the first page it opened with: Back, and the two-finger swipe that goes where Back goes,
    /// leave it open, as in Arc 1.178 (its Go Back is disabled there and a real trackpad swipe on the page
    /// keeps the Peek, Victor, 18 Dec 2026). Only the swipe on the dimmed page around the card closes it (#944).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1976"))
    func backOnAPeeksFirstPageLeavesItOpen() {
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: true) == .none)
        #expect(LittleWindowBack.step(pageCanGoBack: true, hasPage: true, peek: true) == .history)
    }

    /// Settings ▸ Links ▸ "Swipe back on a Peek's first page to close it" (amatsus, Arc before January 2026, Zen):
    /// on, Back on a Peek's first page closes it as a Little Window's does; pages behind it come first, and a
    /// Peek with no page yet has nothing to close. Off by default, so a Peek stays as in today's Arc (#1976).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2062"))
    func backOnAPeeksFirstPageClosesItWhenAsked() {
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: true, peekClosesOnBack: true) == .close)
        #expect(LittleWindowBack.step(pageCanGoBack: true, hasPage: true, peek: true, peekClosesOnBack: true) == .history)
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: false, peek: true, peekClosesOnBack: true) == .none)
        #expect(LittleWindowBack.step(pageCanGoBack: false, hasPage: true, peek: true, peekClosesOnBack: false) == .none)
        #expect(!AppSettings().peekClosesOnBack)
    }

    /// The switch is kept in settings.json, and a file from before it reads as off.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2062"))
    func peekClosesOnBackIsSaved() throws {
        var settings = AppSettings()
        settings.peekClosesOnBack = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.peekClosesOnBack)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.peekClosesOnBack)
        #expect(UsageStats.reportedSettings.contains("peekClosesOnBack"))
    }
}

/// The Back arrow in a Little Window's strip: when it shows and where the pill goes, as in Arc's Little Arc.
struct LittleNavButtonsTests {
    /// Arc shows Back only while the page has one behind: a first page has no arrow, so nothing in the strip
    /// closes the window there.
    @Test func backShowsOnlyWithAPageBehind() {
        #expect(!LittleNavButtons.showsBack(canGoBack: false))
        #expect(LittleNavButtons.showsBack(canGoBack: true))
    }

    /// Arc's pill starts at x 83 with no arrow and moves to 5 pt after Back once it shows (x 113).
    @Test func thePillMovesAsArcsDoes() {
        #expect(LittleNavButtons.pillLeft(showsBack: false) == 83)
        #expect(LittleNavButtons.pillLeft(showsBack: true) == 113)
        #expect(LittleNavButtons.pillLeft(showsBack: true) == LittleNavButtons.backLeft + LittleNavButtons.size + 5)
    }

    /// A point is on Back only while it shows; with no arrow the same x is the strip, not a button.
    @Test func aPointIsOnBackOnlyWhileItShows() {
        let back = LittleNavButtons.backLeft, size = LittleNavButtons.size
        #expect(LittleNavButtons.isOnBack(back, showsBack: true))
        #expect(LittleNavButtons.isOnBack(back + size - 1, showsBack: true))
        #expect(!LittleNavButtons.isOnBack(back - 1, showsBack: true))
        #expect(!LittleNavButtons.isOnBack(back + size, showsBack: true))
        #expect(!LittleNavButtons.isOnBack(back + size / 2, showsBack: false))
    }

    /// Arc's measures: Back's 30 pt square from x 78, clear of the traffic lights (the last at x 61, 12 pt wide),
    /// its chevron near x 93.5.
    @Test func backSitsWhereArcsDoes() {
        #expect(LittleNavButtons.size == 30)
        #expect(LittleNavButtons.backLeft == 78)
        #expect(LittleNavButtons.backLeft > 61 + 6)
        #expect(abs(LittleNavButtons.backLeft + LittleNavButtons.size / 2 - 93.5) <= 1)
    }
}

/// A two-finger swipe over a Little Window's address bar goes where Back and Forward go (GitHub
/// #495, bensk: "Could a swipe over the address bar work as well?").
struct LittleBarSwipeTests {
    /// Feeds `steps` scroll events of (dx, dy) and lets go.
    private func swipe(_ steps: [(CGFloat, CGFloat)], inverted: Bool = true, cancelled: Bool = false) -> LittleBarSwipe.Direction? {
        var s = LittleBarSwipe()
        s.begin()
        for (dx, dy) in steps { _ = s.move(dx: dx, dy: dy, inverted: inverted) }
        return s.end(cancelled: cancelled)
    }

    /// The reporter's case: fingers to the right over the bar go back; to the left, forward.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/495"))
    func fingersRightGoBackLeftGoForward() {
        #expect(swipe(Array(repeating: (8, 0), count: 10)) == .back)
        #expect(swipe(Array(repeating: (-8, 0), count: 10)) == .forward)
        // Natural scrolling off reports the deltas the other way round; the fingers still decide.
        #expect(swipe(Array(repeating: (-8, 0), count: 10), inverted: false) == .back)
    }

    /// A short swipe, one taken back, one that started up or down, or one the system took: nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/495"))
    func shortVerticalOrTakenBackSwipesDoNothing() {
        #expect(swipe(Array(repeating: (8, 0), count: 5)) == nil)
        #expect(swipe(Array(repeating: (8, 0), count: 10) + Array(repeating: (-8, 0), count: 8)) == nil)
        #expect(swipe([(1, 8)] + Array(repeating: (12, 0), count: 10)) == nil)
        #expect(swipe(Array(repeating: (8, 0), count: 10), cancelled: true) == nil)
    }

    /// The bar keeps a sideways swipe's events, and leaves an upright one's to the window.
    @Test func keepsOnlySidewaysEvents() {
        var s = LittleBarSwipe()
        s.begin()
        let early = s.move(dx: 3, dy: 0, inverted: true)
        let sideways = s.move(dx: 5, dy: 1, inverted: true)
        #expect(!early && sideways)
        s.begin()
        let upright = s.move(dx: 1, dy: 9, inverted: true)
        let after = s.move(dx: 30, dy: 0, inverted: true)
        #expect(!upright && !after)
        var idle = LittleBarSwipe()
        let untouched = idle.move(dx: 30, dy: 0, inverted: true)
        let ended = idle.end()
        #expect(!untouched && ended == nil)
    }
}
