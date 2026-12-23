import Testing
@testable import CraCore

/// GitHub #2457: "Separate From Pinned Tab" (⌘-click on a navigated-away pinned tab's favicon)
/// created a fresh Today tab and reloaded the URL instead of carrying over the live page's state.
struct SeparatedPinnedPageTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2457"))
    func theSeparatedTabTakesThePinnedTabsLivePage() {
        #expect(SeparatedPinnedPage.decide(pinnedPage: (live: true, askingBeforeClose: false)) == .handOver)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2457"))
    func nothingLiveToHandOver() {
        #expect(SeparatedPinnedPage.decide(pinnedPage: nil) == .loadFresh)
        #expect(SeparatedPinnedPage.decide(pinnedPage: (live: false, askingBeforeClose: false)) == .loadFresh)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2457"))
    func pendingCloseStaysWithPinnedTab() {
        #expect(SeparatedPinnedPage.decide(pinnedPage: (live: true, askingBeforeClose: true)) == .loadFresh)
        #expect(SeparatedPinnedPage.decide(pinnedPage: (live: false, askingBeforeClose: true)) == .loadFresh)
    }
}
