import CraCore
import Foundation
import Testing

/// A space's own search engine (GitHub #306): typed text in a space with one searches it, a space
/// without one searches the profile's default.
struct SpaceSearchEngineTests {
    typealias E = SiteSearchTests
    static let bing = ChromiumSearchEngine(id: 7, name: "Microsoft Bing", keyword: "bing.com", url: "https://www.bing.com/search?q={searchTerms}",
                                           prepopulateID: 3, safeForAutoreplace: true, isActive: 0)
    /// The profile's keywords table, as SiteSearchTests has it.
    static let rows = [E.google, E.yahoo, bing, E.duck, E.autoYouTube, E.history, E.wiki]

    @Test(.bug("https://github.com/crabrowser/cra/issues/306"))
    func aSpaceSearchesItsOwnEngine() {
        let engine = ChromiumSearchEngine.forSpace(keyword: "duckduckgo.com", default: E.google, among: Self.rows)
        #expect(engine == E.duck)
        #expect(engine.searchURL("cra browser") == "https://duckduckgo.com/?q=cra%20browser")
        // Keywords are matched without case, as Chromium's are.
        #expect(ChromiumSearchEngine.forSpace(keyword: "DK.Yahoo.com", default: E.google, among: Self.rows) == E.yahoo)
        // An engine the user added on the settings page counts too.
        #expect(ChromiumSearchEngine.forSpace(keyword: "wda", default: E.google, among: Self.rows) == E.wiki)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/306"))
    func withoutOneTheSpaceInheritsTheDefault() {
        #expect(ChromiumSearchEngine.forSpace(keyword: nil, default: Self.bing, among: Self.rows) == Self.bing)
        #expect(ChromiumSearchEngine.forSpace(keyword: "", default: Self.bing, among: Self.rows) == Self.bing)
        // An engine since removed from the profile, or never in it, falls back to the default…
        #expect(ChromiumSearchEngine.forSpace(keyword: "gone.example", default: Self.bing, among: Self.rows) == Self.bing)
        // …and the starter pack is no search engine.
        #expect(ChromiumSearchEngine.forSpace(keyword: "@history", default: Self.bing, among: Self.rows) == Self.bing)
    }

    @Test func beforeWebDataLoadsCrasOwnListStandsIn() {
        // A profile that hasn't loaded yet has no rows; Cra's own engines still resolve.
        let kagi = ChromiumSearchEngine.forSpace(keyword: "kagi.com", default: E.google, among: [])
        #expect(kagi.searchURL("x") == "https://kagi.com/search?q=x")
        #expect(ChromiumSearchEngine.spaceChoices(among: []).map(\.keyword)
                == ["google.com", "duckduckgo.com", "bing.com", "search.brave.com", "kagi.com", "ecosia.org", "startpage.com"])
    }

    @Test func theMenuOffersBuiltInAndAddedEnginesOnly() {
        #expect(ChromiumSearchEngine.spaceChoices(among: Self.rows).map(\.keyword)
                == ["google.com", "dk.yahoo.com", "bing.com", "duckduckgo.com", "wda", "search.brave.com", "kagi.com", "ecosia.org", "startpage.com"])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/306"))
    func theEngineIsSavedWithTheSpace() throws {
        let doc = SidebarDocument.fresh()
        var space = try #require(doc.spaces.first)
        #expect(space.searchEngine == nil)
        space.searchEngine = "duckduckgo.com"
        let data = try JSONEncoder().encode(space)
        #expect(try JSONDecoder().decode(Space.self, from: data).searchEngine == "duckduckgo.com")
        // A space saved before #306 has no key and inherits; one without an engine writes none,
        // so its file stays as older Cra wrote it.
        space.searchEngine = nil
        let plain = try JSONEncoder().encode(space)
        #expect(!String(decoding: plain, as: UTF8.self).contains("searchEngine"))
        #expect(try JSONDecoder().decode(Space.self, from: plain).searchEngine == nil)
    }

    // MARK: Settings names the spaces that search elsewhere (GitHub #2481)

    /// A fresh document's space, named, with an engine of its own.
    private func space(_ title: String, _ keyword: String?) throws -> Space {
        var space = try #require(SidebarDocument.fresh().spaces.first)
        space.title = title
        space.searchEngine = keyword
        return space
    }

    /// The report: Bing (then Google) is the profile's engine, Startpage isn't in its list any more, and the space
    /// searches Startpage all the same.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2481"))
    func settingsNamesASpaceThatSearchesAnotherEngine() throws {
        let home = try space("Home", nil), work = try space("Work", "startpage.com")
        for engine in [Self.bing, E.google] {
            let list = SpaceSearchElsewhere.list([home, work], default: engine, among: Self.rows)
            #expect(list.map(\.id) == [work.id])
            #expect(list.map(\.space) == ["Work"] && list.map(\.engine) == ["Startpage"])
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2481"))
    func aSpaceThatSearchesTheProfilesEngineIsNotNamed() throws {
        let gone = try space("Gone", "gone.example"), none = try space("None", nil), own = try space("Own", "BING.com")
        #expect(SpaceSearchElsewhere.list([gone, none, own], default: Self.bing, among: Self.rows).isEmpty)
        // Its own engine stays its own: the profile takes another, and the space is named.
        #expect(SpaceSearchElsewhere.list([gone, none, own], default: E.google, among: Self.rows).map(\.engine) == ["Microsoft Bing"])
    }
}
