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
        watch.started()
        let nextLoad = watch.takes(at: Self.loaded)
        #expect(nextLoad)
    }

    /// No entry, no title, the address for a title or the same title: nothing changes.
    @Test func nothingToChange() {
        #expect(HistoryTitle.retitled(nil, title: "CRA-12 Command bar jumps") == nil)
        #expect(HistoryTitle.retitled(Self.issue, title: "  ") == nil)
        #expect(HistoryTitle.retitled(Self.issue, title: Self.issue.url) == nil)
        #expect(HistoryTitle.retitled(Self.issue, title: "Linear") == nil)
    }
}
