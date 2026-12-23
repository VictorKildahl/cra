import Foundation
import Testing
@testable import CraCore

/// A Boost's Size as the site's zoom (#2320 item 26).
struct BoostZoomsTests {
    static let level = { (factor: Double) in PageZoomSteps.level(factor: factor) }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aBoostsSizeIsTheSitesZoom() throws {
        var zooms = BoostZooms()
        #expect(zooms.needsChange(to: 1.5, host: "example.com", profile: "Default"))
        let first = zooms.change(to: 1.5, host: "example.com", profile: "Default", level: 0)
        let given = try #require(first)
        #expect(PageZoomSteps.label(level: given) == "150%")
        // ⌘+ from there is Chrome's next step.
        let next = try #require(PageZoomSteps.next(from: given, zoomIn: true))
        #expect(PageZoomSteps.label(level: next) == "175%")
        // The page commits again, or another tab of the site does: the user's 175 % stands.
        #expect(!zooms.needsChange(to: 1.5, host: "example.com", profile: "Default"))
        let again = zooms.change(to: 1.5, host: "example.com", profile: "Default", level: next)
        #expect(again == nil)
        // The next click on Size wins again.
        let clicked = zooms.change(to: 0.9, host: "example.com", profile: "Default", level: next)
        #expect(clicked == Self.level(0.9))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aSizeTakenAwayGoesBackTo100() {
        var zooms = BoostZooms()
        _ = zooms.change(to: 0.9, host: "example.com", profile: "Default", level: 0)
        let off = zooms.change(to: nil, host: "example.com", profile: "Default", level: Self.level(0.9))
        #expect(off == 0)
        #expect(zooms == BoostZooms(), "nothing is kept for the site")
        // Zoomed by hand since: turning the Boost off leaves that zoom.
        _ = zooms.change(to: 1.25, host: "example.com", profile: "Default", level: 0)
        let zoomedSince = zooms.change(to: nil, host: "example.com", profile: "Default", level: Self.level(2))
        #expect(zoomedSince == nil)
        #expect(zooms == BoostZooms())
        // A site no Boost sized is never touched.
        let unsized = zooms.change(to: nil, host: "example.com", profile: "Default", level: Self.level(2))
        #expect(unsized == nil)
    }

    @Test func eachProfileAndHostHasItsOwn() {
        var zooms = BoostZooms()
        _ = zooms.change(to: 1.1, host: "example.com", profile: "Default", level: 0)
        #expect(zooms.needsChange(to: 1.1, host: "www.example.com", profile: "Default"))
        #expect(zooms.needsChange(to: 1.1, host: "example.com", profile: "incognito"))
        _ = zooms.change(to: 1.1, host: "example.com", profile: "incognito", level: 0)
        zooms.forget(profile: "incognito")
        #expect(zooms.sizes == ["Default": ["example.com": 1.1]])
    }

    @Test func theLastBoostWithASizeWins() {
        var plain = Boost(host: "example.com", name: "Plain"), small = plain, large = plain
        plain.textScale = 1; small.textScale = 0.9; large.textScale = 1.5
        #expect(BoostZooms.size(of: [plain]) == nil)
        #expect(BoostZooms.size(of: []) == nil)
        #expect(BoostZooms.size(of: [small, large, plain]) == 1.5)
    }

    /// The page's stylesheet leaves the size to the zoom; a WebKit page, whose zoom isn't its site's, and the share
    /// page's CSS keep it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func theStylesheetLeavesTheSizeToTheZoom() {
        var boost = Boost(host: "example.com", name: "Large")
        boost.textScale = 1.5
        #expect(boost.stylesheet(engineTints: true, zoomsSite: true) == "")
        #expect(boost.stylesheet(engineTints: true) == "html { zoom: 1.5 !important; }")
    }
}
