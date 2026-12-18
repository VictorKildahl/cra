import CraCore
import Foundation
import Testing

/// #1920: a space's own row of sites on its home page, saved in sidebar.json beside the space.
struct HomeSpaceSitesTests {
    static let mail = FrequentSites.Site(host: "mail.example", url: "https://mail.example/", title: "Mail")
    static let docs = FrequentSites.Site(host: "docs.example", url: "https://docs.example/", title: "Docs")

    static func shared(_ sites: [FrequentSites.Site], order: [String] = []) -> HomePageChoices {
        var c = HomePageChoices()
        c.pinnedSites = sites
        c.siteOrder = order
        return c
    }

    /// Without its own row a space shows the shared one; with it, its own, whatever the shared row holds.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1920")) func aSpaceShowsItsOwnRowOrTheShared() {
        let shared = Self.shared([Self.mail], order: ["mail.example"])
        #expect(HomeSpaceSites.row(own: nil, shared: shared) == HomeSpaceSites(pinned: [Self.mail], order: ["mail.example"]))
        let own = HomeSpaceSites(pinned: [Self.docs])
        #expect(HomeSpaceSites.row(own: own, shared: shared) == own)
        #expect(HomeSpaceSites.row(own: HomeSpaceSites(), shared: shared).pinned.isEmpty)
    }

    /// Ticking Sites for This Space Only copies the row the space showed, so no card moves; unticking goes back to the shared row.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1920")) func theSwitchCopiesThenLetsGo() {
        let shared = Self.shared([Self.mail, Self.docs], order: ["docs.example", "mail.example"])
        let on = HomeSpaceSites.toggled(nil, shared: shared)
        #expect(on == HomeSpaceSites(pinned: [Self.mail, Self.docs], order: ["docs.example", "mail.example"]))
        #expect(HomeSpaceSites.toggled(on, shared: shared) == nil)
        #expect(HomeSpaceSites.toggled(HomeSpaceSites(), shared: shared) == nil)
    }

    /// Add Website… on a space's own row: last, once by host, eight at most, as on the shared row.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1920")) func addingKeepsTheRowsRules() {
        var row = HomeSpaceSites(pinned: [Self.mail])
        row.add(Self.docs)
        row.add(Self.mail)
        #expect(row.pinned.map(\.host) == ["docs.example", "mail.example"])
        let eight = (1...8).map { FrequentSites.Site(host: "s\($0).example", url: "https://s\($0).example/", title: "S\($0)") }
        var full = HomeSpaceSites(pinned: eight)
        #expect(!full.canAdd(Self.mail))
        #expect(full.canAdd(eight[0]))
        full.add(Self.mail)
        #expect(full.pinned == eight)
    }

    /// A space without its own row writes no field, so sidebar.json is what it was before #1920 and an older Cra reads it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1920")) func noOwnRowWritesNothing() throws {
        let doc = SidebarDocument.fresh()
        let json = String(decoding: try ModelFixtureTests.encoder.encode(doc), as: UTF8.self)
        #expect(!json.contains("homeSites"))
    }

    /// A space's own row survives saving and loading; a site that doesn't read is dropped, and a value that isn't a row
    /// (a hand edit) leaves the space on the shared row without failing the file.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1920")) func savesLoadsAndShrugsOffHandEdits() throws {
        var doc = SidebarDocument.fresh()
        doc.spaces[0].homeSites = HomeSpaceSites(pinned: [Self.mail, Self.docs], order: ["docs.example"])
        let data = try ModelFixtureTests.encoder.encode(doc)
        let back = try ModelFixtureTests.decoder.decode(SidebarDocument.self, from: data)
        #expect(back.spaces[0].homeSites == doc.spaces[0].homeSites)

        var tree = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var spaces = try #require(tree["spaces"] as? [[String: Any]])
        spaces[0]["homeSites"] = ["pinned": [["host": "mail.example", "url": "https://mail.example/", "title": "Mail"], ["host": 7]],
                                  "order": "not a list"]
        tree["spaces"] = spaces
        let lossy = try ModelFixtureTests.decoder.decode(SidebarDocument.self, from: JSONSerialization.data(withJSONObject: tree))
        #expect(lossy.spaces[0].homeSites == HomeSpaceSites(pinned: [Self.mail]))

        spaces[0]["homeSites"] = "nonsense"
        tree["spaces"] = spaces
        let bad = try ModelFixtureTests.decoder.decode(SidebarDocument.self, from: JSONSerialization.data(withJSONObject: tree))
        #expect(bad.spaces[0].homeSites == nil)
        #expect(bad.spaces.count == doc.spaces.count)
    }
}
