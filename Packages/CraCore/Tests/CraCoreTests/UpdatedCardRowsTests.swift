import CraCore
import Foundation
import Testing

/// The "Update Complete!" card's rows: See What's New, Sponsor Cra, and Star on GitHub until it's clicked.
struct UpdatedCardRowsTests {
    @Test func aFreshCardAsksForAStarAtTheBottom() {
        let rows = UpdatedCardRow.rows(AppSettings())
        #expect(rows == [.whatsNew, .sponsor, .star])
        #expect(rows.map(\.title) == ["See What’s New", "Sponsor Cra", "Star on GitHub"])
        #expect(UpdatedCardRow.cardHeight(rows: rows.count) == 104)
    }

    /// Cra can't see who starred, so one click on the row is taken as the star and it stops asking.
    @Test func theStarRowGoesOnceClicked() {
        var s = AppSettings()
        s.answerStarRow()
        #expect(s.askedToStar)
        #expect(UpdatedCardRow.rows(s) == [.whatsNew, .sponsor])
        #expect(UpdatedCardRow.cardHeight(rows: 2) == 80, "Arc's two-row card")
    }

    /// Sponsor and Star go through the site's counted redirects to GitHub; What's new to the release notes, as before.
    @Test func eachRowOpensItsTaggedLink() {
        #expect(UpdatedCardRow.whatsNew.url == "https://crabrowser.app/release-notes?utm_source=cra-app&utm_campaign=whats-new")
        #expect(UpdatedCardRow.sponsor.url == "https://crabrowser.app/go/sponsor?utm_source=cra-app&utm_campaign=updated-card")
        #expect(UpdatedCardRow.star.url == "https://crabrowser.app/go/star?utm_source=cra-app&utm_campaign=updated-card")
    }

    /// Settings from before the row haven't clicked it; the click is saved and syncs to the
    /// person's other Macs (the star is theirs, not the Mac's), and never goes into a report.
    @Test func theClickIsSavedSyncedAndUnreported() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.askedToStar)
        var s = AppSettings()
        s.answerStarRow()
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.askedToStar)
        #expect(s.forSync().askedToStar)
        #expect(AppSettings().applyingSynced(s).askedToStar)
        #expect(UsageStats.unreportedSettings.contains("askedToStar"))
    }

    /// Air Traffic Control on the card's links (#1334): a route that matches a row's own address sends its page to
    /// the route's space, as a URL typed in ⌘T; Sponsor Cra and Star go by the site's redirect, so a route on
    /// GitHub's address moves the new tab once it gets there. With no route, the space in use.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1334"))
    func cardLinksFollowAirTrafficControl() {
        let home = UUID(), work = UUID()
        var s = AppSettings()
        #expect(UpdatedCardRow.allCases.allSatisfy { $0.routedSpace(s) == nil })
        s.linkRoutes = [LinkRoute(text: "crabrowser.app/release-notes", destination: .space(work)),
                        LinkRoute(text: "github.com/sponsors", destination: .space(work))]
        #expect(UpdatedCardRow.whatsNew.routedSpace(s) == work)
        #expect(UpdatedCardRow.sponsor.routedSpace(s) == nil, "its address is the site's redirect, not GitHub's")
        #expect(LinkRedirectRouting.targetSpace(for: "https://github.com/sponsors/VictorKildahl", currentSpaceID: home,
                                                isStandalone: false, routes: s.linkRoutes, spaceAvailable: { _ in true }) == work)
        s.linkRoutes = [LinkRoute(text: "crabrowser.app", destination: .littleWindow(space: nil))]
        #expect(UpdatedCardRow.whatsNew.routedSpace(s) == nil, "a Little Window route keeps it in a tab in the space in use")
    }
}
