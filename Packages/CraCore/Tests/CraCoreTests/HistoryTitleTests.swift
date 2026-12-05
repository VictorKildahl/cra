import CraCore
import Foundation
import Testing

/// A pinned Linear tab's recent pages card listed every issue as "Linear" (30 Nov 2026): history
/// kept the title the page had when its load ended, and Linear puts the issue's in afterwards.
struct HistoryTitleTests {
    static let loaded = Date(timeIntervalSince1970: 1_794_500_000)
    static let issue = HistoryEntry(url: "https://linear.app/cra/issue/CRA-12/command-bar-jumps", title: "Linear",
                                    lastVisit: loaded, visitCount: 1)

    /// The title Linear sets a second after its load ended goes in its history entry.
    @Test func aTitleSetJustAfterTheLoadReplacesTheOneTheVisitWasSavedWith() {
        var watch = HistoryTitle()
        watch.started()
        watch.finished(at: Self.loaded, visit: Self.issue.url)
        let took = watch.takes(at: Self.loaded.addingTimeInterval(1))
        #expect(took)
        let e = HistoryTitle.retitled(Self.issue, title: "CRA-12 Command bar jumps")
        #expect(e?.title == "CRA-12 Command bar jumps")
        #expect(e?.url == Self.issue.url && e?.visitCount == 1)
    }

    /// Linear moves an address opened without the issue's words to one with them (replaceState) as it
    /// sets the title, in either order: the title still goes in the visit saved for the load, the
    /// address the load ended at, not the one the page has moved to.
    @Test func theVisitIsTheAddressTheLoadEndedAt() {
        let opened = "https://linear.app/cra/issue/CRA-12"
        var watch = HistoryTitle()
        watch.leaves()
        watch.started()
        #expect(watch.visit == nil)
        watch.finished(at: Self.loaded, visit: opened)
        // The address moving is a load of its own in Chromium, and keeps the visit.
        watch.started()
        let took = watch.takes(at: Self.loaded.addingTimeInterval(0.3))
        #expect(took && watch.visit == opened)
        // Another page's visit is its own.
        watch.leaves()
        #expect(watch.visit == nil)
    }

    /// While the page loads, its titles count too.
    @Test func whileItLoadsTitlesCount() {
        var watch = HistoryTitle()
        watch.started()
        let took = watch.takes(at: Self.loaded.addingTimeInterval(-30))
        #expect(took)
    }

    /// Five seconds after the load, a new title is the page telling the user something ("(3) Inbox").
    @Test func aTitleSetLaterStaysOut() {
        var watch = HistoryTitle()
        watch.started()
        watch.finished(at: Self.loaded, visit: Self.issue.url)
        let took = watch.takes(at: Self.loaded.addingTimeInterval(HistoryTitle.window))
        #expect(!took)
        var neverLoaded = HistoryTitle()
        let unloaded = neverLoaded.takes(at: Self.loaded)
        #expect(!unloaded)
    }

    /// Ten a load at most, as Chromium; the next load counts again.
    @Test func tenTitlesALoad() {
        var watch = HistoryTitle()
        watch.started()
        for _ in 0..<HistoryTitle.maxChanges {
            let took = watch.takes(at: Self.loaded)
            #expect(took)
        }
        let eleventh = watch.takes(at: Self.loaded)
        #expect(!eleventh)
        watch.leaves()
        watch.started()
        let nextLoad = watch.takes(at: Self.loaded)
        #expect(nextLoad)
    }

    /// A frame that loads after the page (an ad, a mail app's chat) starts the tab loading, and Chromium's history
    /// doesn't count it as the page's load: six seconds after the load, a frame loads and the page then puts "(3)
    /// Inbox" in its title. That stays out, and the visit is still the load's (Greptile on #1029). It went in: the
    /// frame's load opened the window again and nothing ended it, the main frame's load having ended long before.
    @Test func aFrameLoadingLaterLetsNoTitleIn() {
        var watch = HistoryTitle()
        watch.leaves()
        watch.started()
        watch.finished(at: Self.loaded, visit: Self.issue.url)
        watch.stopped()
        watch.started()
        watch.stopped()
        let inbox = watch.takes(at: Self.loaded.addingTimeInterval(7))
        #expect(!inbox)
        #expect(watch.visit == Self.issue.url)
    }

    /// A frame's load is not a new load of the page: its ten titles stay counted.
    @Test func aFrameLoadKeepsTheCount() {
        var watch = HistoryTitle()
        watch.leaves()
        watch.started()
        for _ in 0..<HistoryTitle.maxChanges { _ = watch.takes(at: Self.loaded) }
        watch.started()
        let eleventh = watch.takes(at: Self.loaded)
        #expect(!eleventh)
    }

    /// No entry, no title, the address for a title or the same title: nothing changes.
    @Test func nothingToChange() {
        #expect(HistoryTitle.retitled(nil, title: "CRA-12 Command bar jumps") == nil)
        #expect(HistoryTitle.retitled(Self.issue, title: "  ") == nil)
        #expect(HistoryTitle.retitled(Self.issue, title: Self.issue.url) == nil)
        #expect(HistoryTitle.retitled(Self.issue, title: "Linear") == nil)
    }

    /// A Reddit post opened from the home page (pushState) is a page of its own: its title goes in its visit, and the
    /// home page's row in the command bar keeps the home page's. replaceState (Linear) and a link to #part keep the
    /// load's visit.
    @Test func aPagePushedWithinTheDocumentTakesItsOwnTitles() {
        let home = "https://www.reddit.com/", post = "https://www.reddit.com/r/swift/comments/abc/a_post/"
        var watch = HistoryTitle()
        watch.started()
        watch.finished(at: Self.loaded, visit: home)
        watch.stopped()
        for _ in 0..<HistoryTitle.maxChanges - 1 { _ = watch.takes(at: Self.loaded) }
        // Read for a minute, then open a post: its title still gets in.
        let opened = Self.loaded.addingTimeInterval(60)
        let pushed = watch.movedWithinPage(to: post, replaced: false, at: opened)
        #expect(pushed && watch.visit == post)
        let first = watch.takes(at: opened.addingTimeInterval(1)), second = watch.takes(at: opened.addingTimeInterval(1))
        #expect(first && second)
        let replaced = watch.movedWithinPage(to: post + "?sort=new", replaced: true, at: opened)
        let part = watch.movedWithinPage(to: post + "?sort=new#comments", replaced: false, at: opened)
        #expect(!replaced && !part && watch.visit == post)
    }

    /// A link to a part of the page after replaceState moved its address is no page of its own: it was measured
    /// against the load's visit, and `/b#comments` became a visit of its own (Greptile on #1247).
    @Test func aPartOfAReplacedAddressKeepsTheVisit() {
        let issue = "https://linear.app/cra/issue/CRA-1", named = issue + "/a-named-issue"
        var watch = HistoryTitle()
        watch.started()
        watch.finished(at: Self.loaded, visit: issue)
        watch.stopped()
        let replaced = watch.movedWithinPage(to: named, replaced: true, at: Self.loaded)
        let part = watch.movedWithinPage(to: named + "#comments", replaced: false, at: Self.loaded)
        #expect(!replaced && !part && watch.visit == issue)
    }
}
