import Testing
@testable import CraCore

/// GitHub #1113 (Discord, 2 Dec 2026): a split started from a pinned tab loaded its copy anew and slept the pinned
/// tab's page, so the page's history, sessionStorage and a sign-in held there were lost. Arc keeps the session.
struct SplitCopyPageTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1113"))
    func theCopyTakesThePinnedTabsLivePage() {
        #expect(SplitCopyPage.decide(copyHasPage: false, pinnedPage: (live: true, pictureInPicture: false)) == .handOver)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1113"))
    func nothingLiveToHandOver() {
        // A copy that already shows a page keeps it; the pinned tab's page sleeps, as before.
        #expect(SplitCopyPage.decide(copyHasPage: true, pinnedPage: (live: true, pictureInPicture: false)) == .sleep)
        // An asleep or unmade page has nothing to give: the copy loads the address.
        #expect(SplitCopyPage.decide(copyHasPage: false, pinnedPage: (live: false, pictureInPicture: false)) == .sleep)
        #expect(SplitCopyPage.decide(copyHasPage: false, pinnedPage: nil) == .sleep)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1113"))
    func pictureInPictureStaysWithItsTab() {
        for copyHasPage in [false, true] {
            for live in [false, true] {
                #expect(SplitCopyPage.decide(copyHasPage: copyHasPage, pinnedPage: (live: live, pictureInPicture: true)) == .stay)
            }
        }
    }
}
