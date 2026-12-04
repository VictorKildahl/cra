import CraCore
import Foundation
import Testing

/// The "Cra updated!" card's rows: What's new, Sponsor Cra, and Star on GitHub until it's clicked.
struct UpdatedCardRowsTests {
    @Test func aFreshCardAsksForAStarAtTheBottom() {
        let rows = UpdatedCardRow.rows(AppSettings())
        #expect(rows == [.whatsNew, .sponsor, .star])
        #expect(rows.map(\.title) == ["What’s new", "Sponsor Cra", "Star on GitHub"])
        #expect(UpdatedCardRow.cardHeight(rows: rows.count) == 102 + 31.7)
    }

    /// Cra can't see who starred, so one click on the row is taken as the star and it stops asking.
    @Test func theStarRowGoesOnceClicked() {
        var s = AppSettings()
        s.answerStarRow()
        #expect(s.askedToStar)
        #expect(UpdatedCardRow.rows(s) == [.whatsNew, .sponsor])
        #expect(UpdatedCardRow.cardHeight(rows: 2) == 102, "Arc's two-row card")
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
}
