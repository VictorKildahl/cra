import CraCore
import Foundation
import Testing

/// The notice that a page plays with Safari's engine: words only under the compass in the address field on the first
/// visit to a service, folded into the compass after 3 s, only the compass on a later visit, and gone with its tab.
/// It sat at the top right of the page over the site's Sign In until its ✕, and stayed there over the next tab.
struct SafariEngineNoticeTests {
    let netflix = UUID(), appleTV = UUID(), chromium = UUID()
    let start = Date(timeIntervalSinceReferenceDate: 0)

    /// A first visit to `service` in `tab`, its notice shown at `start`.
    private func shown(_ service: String = "Apple TV", tab: UUID) -> SafariEngineNotice {
        var n = SafariEngineNotice()
        _ = n.offer(tab: tab, service: service, told: false, webEngine: .chromium, switchedForOneVideo: false)
        _ = n.show(tab: tab, service: service, now: start)
        return n
    }

    /// Offered as a page of `service` shows in `tab`, Chromium the web engine.
    private func offer(_ n: inout SafariEngineNotice, _ service: String?, tab: UUID?, told: Bool = false) -> Bool {
        n.offer(tab: tab, service: service, told: told, webEngine: .chromium, switchedForOneVideo: false)
    }

    @Test func theWordsSayWhichEnginePlaysTheService() {
        #expect(SafariEngineNotice.text(service: "Apple TV") == "Apple TV plays with Safari's engine")
    }

    @Test func theFirstVisitShowsTheNoticeAfterItsDelay() {
        var n = SafariEngineNotice()
        let offered = offer(&n, "Apple TV", tab: appleTV)
        #expect(offered)
        #expect(SafariEngineNotice.delay == 0.6)
        #expect(n.foldsAt == nil)
        // Waiting its 0.6 s: offered once, not again as the page's toolbar state syncs again.
        let again = offer(&n, "Apple TV", tab: appleTV)
        #expect(!again)
        let showed = n.show(tab: appleTV, service: "Apple TV", now: start)
        #expect(showed)
        #expect(n.notice?.service == "Apple TV" && n.notice?.tab == appleTV && n.notice?.shownAt == start)
        // Shown once: the same tab syncing again keeps it, neither showing it again nor taking it away.
        let twice = n.show(tab: appleTV, service: "Apple TV", now: start + 1)
        let leaves = n.follow(tab: appleTV, service: "Apple TV")
        #expect(!twice && !leaves)
        #expect(n.notice?.shownAt == start)
    }

    @Test func itFoldsIntoTheCompassAfterThreeSecondsAndTellsTheService() {
        var n = shown(tab: appleTV)
        #expect(SafariEngineNotice.foldsAfter == 3)
        #expect(n.foldsAt == start + 3)
        let early = n.fold(now: start + 2.9)
        #expect(early == nil)
        #expect(n.notice != nil)
        let folded = n.fold(now: start + 3)
        #expect(folded == "Apple TV")
        #expect(n.notice == nil)
        let after = n.fold(now: start + 4)
        #expect(after == nil)
    }

    @Test func aLaterVisitShowsOnlyTheCompass() {
        // The fold told the service: its next page gets no notice, only the compass.
        var n = SafariEngineNotice()
        let offered = offer(&n, "Apple TV", tab: appleTV, told: true)
        #expect(!offered)
        #expect(n.notice == nil)
        #expect(SafariEngineNotice.showsCompass(service: "Apple TV", webEngine: .chromium))
    }

    @Test func theCompassMarksOnlyPagesSafarisEnginePlays() {
        #expect(!SafariEngineNotice.showsCompass(service: nil, webEngine: .chromium))
        // Safari's engine for every page is the user's own choice: no compass, and no notice.
        #expect(!SafariEngineNotice.showsCompass(service: "This site", webEngine: .webKit))
        var n = SafariEngineNotice()
        let offered = n.offer(tab: appleTV, service: "This site", told: false, webEngine: .webKit, switchedForOneVideo: false)
        #expect(!offered)
    }

    @Test func aPageMovedForOneVideoGetsNoNotice() {
        // That page asked first (the protected video prompt): the compass shows, the notice doesn't.
        var n = SafariEngineNotice()
        let offered = n.offer(tab: chromium, service: "This video", told: false, webEngine: .chromium, switchedForOneVideo: true)
        #expect(!offered)
    }

    @Test func aChromiumPageOrNoTabGetsNoNotice() {
        var n = SafariEngineNotice()
        let chromiumPage = offer(&n, nil, tab: chromium)
        let noTab = offer(&n, "Apple TV", tab: nil)
        #expect(!chromiumPage && !noTab)
    }

    @Test func itLeavesWithItsTabUntold() {
        // Netflix's notice stayed over a Chromium page after a switch to it. It goes with its tab now, and its service is
        // not told: the next visit shows it again.
        var n = shown("Netflix", tab: netflix)
        let leaves = n.follow(tab: chromium, service: nil)
        #expect(leaves)
        #expect(n.notice == nil)
        let folded = n.fold(now: start + 3)
        #expect(folded == nil)
        let back = offer(&n, "Netflix", tab: netflix)
        #expect(back)
    }

    @Test func itLeavesWhenItsTabCloses() {
        // The window shows no tab, or another one in the closed tab's place.
        var n = shown(tab: appleTV)
        let noTab = n.follow(tab: nil, service: nil)
        #expect(noTab)
        n = shown(tab: appleTV)
        let anotherTab = n.follow(tab: netflix, service: "Netflix")
        #expect(anotherTab)
    }

    @Test func itLeavesWhenItsTabLeavesTheServicesPage() {
        // The same tab goes on to a page Chromium plays: no notice over it.
        var n = shown(tab: appleTV)
        let leaves = n.follow(tab: appleTV, service: nil)
        #expect(leaves)
        #expect(n.notice == nil)
    }

    @Test func aSwitchToAnotherServiceOffersItsOwnNotice() {
        var n = shown("Netflix", tab: netflix)
        let leaves = n.follow(tab: appleTV, service: "Apple TV")
        let offered = offer(&n, "Apple TV", tab: appleTV)
        let showed = n.show(tab: appleTV, service: "Apple TV", now: start + 1)
        #expect(leaves && offered && showed)
        let folded = n.fold(now: start + 4)
        #expect(folded == "Apple TV")
    }

    @Test func aNoticeStillWaitingIsDroppedAndNeverShows() {
        var n = SafariEngineNotice()
        _ = offer(&n, "Apple TV", tab: appleTV)
        // A switch within the delay: nothing is on screen to take away.
        let leaves = n.follow(tab: chromium, service: nil)
        #expect(!leaves)
        #expect(n.notice == nil)
        let showed = n.show(tab: chromium, service: nil, now: start)
        #expect(!showed)
        // The delay ends on another tab without a sync between: dropped then, not shown over that tab.
        _ = offer(&n, "Apple TV", tab: appleTV)
        let elsewhere = n.show(tab: chromium, service: nil, now: start)
        #expect(!elsewhere)
        #expect(n.notice == nil)
    }

    @Test func aDroppedNoticeComesAgain() {
        // The window left full screen with the notice up: it went untold.
        var n = shown(tab: appleTV)
        n.drop()
        #expect(n.notice == nil)
        let again = offer(&n, "Apple TV", tab: appleTV)
        #expect(again)
    }
}
