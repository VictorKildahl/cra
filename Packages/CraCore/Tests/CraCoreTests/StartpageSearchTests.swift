import CraCore
import Foundation
import Testing

/// Startpage as a search engine on the Mac and the iPhone, with its public search address (Startpage said no agreement
/// is needed, 2 Dec 2026). Chromium's built-in list doesn't have it, so Cra offers it beside the profile's own engines.
struct StartpageSearchTests {
    typealias E = SiteSearchTests

    @Test func searchesAndSuggestsWithStartpagesOwnAddresses() {
        let engine = ChromiumSearchEngine(.startpage)
        #expect(engine.name == "Startpage" && engine.keyword == "startpage.com" && !engine.isBuiltIn)
        #expect(engine.searchURL("cra browser") == "https://www.startpage.com/sp/search?query=cra%20browser")
        #expect(engine.suggestURL == "https://www.startpage.com/osuggestions?q={searchTerms}")
        #expect(engine.faviconURL == "https://www.startpage.com/favicon.ico")
        // As Chromium's default it is written the way Kagi is: a pref Chromium reads back to the same engine.
        #expect(ChromiumSearchEngine(templateURLData: engine.templateURLData) == engine)
    }

    /// Cra's own engines after the built-in ones, Bing, Brave, Kagi and Ecosia among them where the profile's list lacks them.
    static let crasOwn = ["bing.com", "search.brave.com", "kagi.com", "ecosia.org", "startpage.com"]

    @Test func settingsOffersStartpageAfterTheBuiltInEngines() {
        let builtIn = [E.google, E.duck]
        let list = ChromiumSearchEngine.settingsChoices(builtIn: builtIn, current: E.google)
        #expect(list.map(\.keyword) == ["google.com", "duckduckgo.com"] + Self.crasOwn)
        // Picked, it stays in its place rather than being put first as an unknown current engine.
        let picked = ChromiumSearchEngine.settingsChoices(builtIn: builtIn, current: ChromiumSearchEngine(.startpage))
        #expect(picked.map(\.keyword) == ["google.com", "duckduckgo.com"] + Self.crasOwn)
        // An engine the menu doesn't otherwise have (one from an older Cra setting, or one Chromium found) still leads it.
        let found = ChromiumSearchEngine(name: "Qwant", keyword: "qwant.com", url: "https://www.qwant.com/?q={searchTerms}")
        let first = ChromiumSearchEngine.settingsChoices(builtIn: builtIn, current: found)
        #expect(first.map(\.keyword) == ["qwant.com", "google.com", "duckduckgo.com"] + Self.crasOwn)
    }

    @Test func aStartpageTheUserAddedIsNotOfferedTwice() {
        let own = ChromiumSearchEngine(id: 40, name: "SP", keyword: "sp", url: "https://startpage.com/do/search?q={searchTerms}",
                                       prepopulateID: 0, safeForAutoreplace: false, isActive: 0)
        let rest = ["duckduckgo.com", "bing.com", "search.brave.com", "kagi.com", "ecosia.org"]
        #expect(ChromiumSearchEngine.settingsChoices(builtIn: [E.google, own], current: E.google).map(\.keyword) == ["google.com", "sp"] + rest)
        #expect(ChromiumSearchEngine.spaceChoices(among: [E.google, own]).map(\.keyword) == ["google.com", "sp"] + rest)
    }

    @Test func aSpaceCanSearchStartpageInAProfileWithoutIt() {
        let engine = ChromiumSearchEngine.forSpace(keyword: "startpage.com", default: E.google, among: [E.google, E.duck])
        #expect(engine.searchURL("x") == "https://www.startpage.com/sp/search?query=x")
    }

    @Test func picksSaveAndLoadInSettings() throws {
        var settings = AppSettings()
        settings.searchEngine = .startpage
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.searchEngine == .startpage)
        // Cra's setting follows a pick of Startpage by its keyword, as SearchEngines.setDefault looks it up.
        #expect(SearchEngine.allCases.first { ChromiumSearchEngine($0).keyword == "startpage.com" } == .startpage)
    }

    @Test func theIPhoneSearchesStartpageAndKnowsItsResults() throws {
        #expect(MobileSearchEngine.startpage.searchURL("a b&c") == "https://www.startpage.com/sp/search?query=a%20b%26c")
        #expect(MobileSearchEngine.startpage.suggestURL("a b")?.absoluteString == "https://www.startpage.com/osuggestions?q=a%20b")
        #expect(MobileSearchEngine.startpage.query(fromResultsURL: "https://www.startpage.com/sp/search?query=best+pizza&cat=web") == "best pizza")
        #expect(MobileSearchEngine.startpage.query(fromResultsURL: "https://www.startpage.com/sp/search?q=x") == nil, "Startpage's search is `query`")
        #expect(MobileSearchEngine.startpage.query(fromResultsURL: "https://www.startpage.com/en/privacy-policy/?query=x") == nil)
        #expect(MobileSearchChoice.all(browseForMeAvailable: false).contains(.engine(.startpage)))
        let settings = try JSONDecoder().decode(MobileSettings.self, from: Data(#"{"searchEngine":"startpage"}"#.utf8))
        #expect(settings.searchEngine == .startpage)
    }
}
