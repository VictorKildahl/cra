import CraCore
import Foundation
import Testing

/// Search engines added in Settings ▸ Profiles with one field, the address with %s: Cra makes the name and the keyword,
/// keeps one list for the whole app, and every profile's command bar and Search engine menu take it.
struct CustomSearchEngineTests {
    typealias E = SiteSearchTests

    private func added(_ text: String, existing: [CustomSearchEngine] = [], others: [ChromiumSearchEngine] = []) throws -> CustomSearchEngine {
        try CustomSearchEngine.parse(text, existing: existing, others: others).get()
    }

    @Test func oneFieldMakesTheNameAndTheKeywordFromTheHost() throws {
        let github = try added("https://github.com/search?q=%s")
        #expect((github.name, github.keyword, github.address) == ("GitHub", "github.com", "https://github.com/search?q=%s"))
        // No scheme: https://, as a typed address gets. Arc's name for one of its sites, under any of its subdomains.
        let wiki = try added("  en.wikipedia.org/w/index.php?search=%s ")
        #expect((wiki.name, wiki.keyword, wiki.address) == ("Wikipedia", "en.wikipedia.org", "https://en.wikipedia.org/w/index.php?search=%s"))
        // www. leaves the keyword; the site's own label names it.
        let perplexity = try added("https://www.perplexity.ai/search?q=%s")
        #expect((perplexity.name, perplexity.keyword) == ("Perplexity", "perplexity.ai"))
        #expect(try added("https://search.brave.com/search?q=%s").name == "Brave")
        #expect(try added("https://www.bbc.co.uk/search?q=%s").name == "Bbc")
        #expect(try added("http://127.0.0.1:8080/?q=%s").name == "127.0.0.1")
    }

    @Test func theFieldTakesOnlyAWebAddressWithPercentS() {
        #expect(CustomSearchEngine.parse("https://example.com/search?q=", existing: []) == .failure(.noQuery))
        #expect(CustomSearchEngine.parse("not an address %s", existing: []) == .failure(.notAnAddress))
        #expect(CustomSearchEngine.parse("ftp://example.com/%s", existing: []) == .failure(.notAnAddress))
        #expect(CustomSearchEngine.parse("", existing: []) == .failure(.notAnAddress))
        #expect(CustomSearchEngine.Problem.noQuery.message.contains("%s"))
    }

    @Test func aWwwOnlyHostIsNotAnAddress() throws {
        for bad in [
            "https://www./search?q=%s",
            "http://www./search?q=%s",
            "www./search?q=%s",
            "https://WWW./search?q=%s",
            "https://www.:8080/search?q=%s",
            "https://www./search?q=",
        ] {
            #expect(CustomSearchEngine.parse(bad, existing: []) == .failure(.notAnAddress), "\(bad)")
        }
        var settings = AppSettings()
        #expect(settings.addSearchEngine("https://www./search?q=%s") == .failure(.notAnAddress))
        #expect(settings.customSearchEngines.isEmpty)
        #expect(settings.setSiteSearchAddress("https://www./search?q=%s", forHost: "amazon.com") == .notAnAddress)
        #expect(settings.siteSearchAddresses.isEmpty)

        // Hosts that merely start with or repeat www. stay valid.
        let regular = try added("https://www.example.com/search?q=%s")
        #expect((regular.name, regular.keyword) == ("Example", "example.com"))
        let prefix = try added("https://wwwx.example.com/search?q=%s")
        #expect((prefix.name, prefix.keyword) == ("Example", "wwwx.example.com"))
        let doubled = try added("https://www.www.example.com/search?q=%s")
        #expect((doubled.name, doubled.keyword) == ("Example", "www.example.com"))
    }

    @Test func addStaysOffUntilTheAddressHoldsPercentS() {
        #expect(!CustomSearchEngine.canAdd(""))
        #expect(!CustomSearchEngine.canAdd("https://example.com/search?q="))
        #expect(CustomSearchEngine.canAdd("example.com/search?q=%s"))
        // While it is off for a typed text, the hint under the field says why; an empty field has the row's caption.
        #expect(CustomSearchEngine.addHint(for: "https://example.com/search?q=") == CustomSearchEngine.Problem.noQuery.message)
        #expect(CustomSearchEngine.addHint(for: "") == nil && CustomSearchEngine.addHint(for: "  ") == nil)
        #expect(CustomSearchEngine.addHint(for: "example.com/search?q=%s") == nil)
    }

    @Test func anAddressIsAddedOnceAndAKeywordInUseGetsANumber() throws {
        let first = try added("https://github.com/search?q=%s")
        #expect(CustomSearchEngine.parse("HTTPS://github.com/search?q=%s", existing: [first]) == .failure(.alreadyAdded("GitHub")))
        // Another address on the same site: the next free keyword.
        let issues = try added("https://github.com/issues?q=%s", existing: [first])
        #expect(issues.keyword == "github.com2")
        // A keyword the profile uses for an engine of its own counts; a site Chromium added while browsing doesn't.
        let used = ChromiumSearchEngine(id: 3, name: "Mine", keyword: "example.com", url: "https://example.com/?s={searchTerms}")
        #expect(try added("https://example.com/find?q=%s", others: [used]).keyword == "example.com2")
        #expect(try added("https://www.youtube.com/results?search_query=%s", others: [E.autoYouTube]).keyword == "youtube.com")
    }

    @Test func chromiumHoldsItAsAnEngineWithItsOwnGUID() throws {
        let engine = try added("https://github.com/search?q=%s&type={code}")
        let chromium = engine.chromium
        #expect(chromium.url == "https://github.com/search?q={searchTerms}&type=%7Bcode%7D")
        #expect(chromium.searchURL("swift testing") == "https://github.com/search?q=swift%20testing&type=%7Bcode%7D")
        #expect(chromium.syncGUID == engine.id.uuidString.lowercased() && engine.isSame(as: chromium))
        #expect(chromium.takesTab && !chromium.isBuiltIn)
        // Written as a profile's default, it reads back the same, GUID and all.
        #expect(ChromiumSearchEngine(templateURLData: chromium.templateURLData) == chromium)
        #expect(!engine.isSame(as: E.google))
    }

    @Test func everyProfileTakesItsKeywordWithTab() throws {
        var gh = try added("https://github.com/search?q=%s")
        gh.keyword = "gh"
        let keywords = CustomSearchEngine.joined([E.google, E.duck, E.wiki], [gh])
        #expect(keywords.map(\.keyword) == ["google.com", "duckduckgo.com", "wda", "gh"])
        let site = try #require(SiteSearch.match("gh", completion: nil, keywords: keywords))
        #expect(site.name == "GitHub" && site.searchURL("swift") == "https://github.com/search?q=swift")
        // Space too, where the profile's own setting says Space or Tab (#944).
        #expect(SiteSearch.spaceMatch(before: "gh", after: "gh ", typed: true, keywords: keywords, spaceTriggers: true) == site)
        #expect(SiteSearch.spaceMatch(before: "gh", after: "gh ", typed: true, keywords: keywords, spaceTriggers: false) == nil)
        // Without a list the profile's own engines are all there is.
        #expect(CustomSearchEngine.joined([E.google], []) == [E.google])
    }

    @Test func crasOwnEnginesTakeTabWhereTheProfilesListLacksThem() throws {
        let gh = try added("https://github.com/search?q=%s")
        // The profile's list has Google and DuckDuckGo: the other five of the menu follow the list, in the menu's order.
        let keywords = ChromiumSearchEngine.withCrasOwnKeywords(CustomSearchEngine.joined([E.google, E.duck], [gh]))
        #expect(keywords.map(\.keyword) == ["google.com", "duckduckgo.com", "github.com", "bing.com", "search.brave.com", "kagi.com",
                                            "ecosia.org", "startpage.com"])
        let kagi = try #require(SiteSearch.match("kagi.com", completion: nil, keywords: keywords))
        #expect(kagi.name == "Kagi" && kagi.searchURL("swift") == "https://kagi.com/search?q=swift")
        // Space too, where the profile's own setting says Space or Tab (#944).
        #expect(SiteSearch.spaceMatch(before: "ecosia.org", after: "ecosia.org ", typed: true, keywords: keywords, spaceTriggers: true)?.name == "Ecosia")
        // The profile's own Ecosia, under another keyword: that one, and no second.
        let eco = ChromiumSearchEngine(id: 21, name: "Ecosia", keyword: "eco", url: "https://www.ecosia.org/search?q={searchTerms}&addon=chrome",
                                       prepopulateID: 101, safeForAutoreplace: true, isActive: 0)
        #expect(!ChromiumSearchEngine.withCrasOwnKeywords([E.google, eco]).contains { $0.keyword == "ecosia.org" })
        // A site Chromium added while browsing takes no Tab, so Cra's own Kagi does.
        let autoKagi = ChromiumSearchEngine(id: 40, name: "Kagi", keyword: "kagi.com", url: "https://kagi.com/search?q={searchTerms}",
                                            safeForAutoreplace: true, isActive: 0)
        let withAuto = ChromiumSearchEngine.withCrasOwnKeywords([E.google, autoKagi])
        #expect(SiteSearch.match("kagi.com", completion: nil, keywords: withAuto) == SiteSearch(ChromiumSearchEngine(.kagi)))
        // An engine of the list with Kagi's keyword is the one Tab takes.
        let mine = try added("https://kagi.com/search?q=%s&r=no")
        let first = ChromiumSearchEngine.withCrasOwnKeywords(CustomSearchEngine.joined([E.google], [mine]))
        #expect(first.filter { $0.keyword == "kagi.com" } == [mine.chromium])
    }

    @Test func aBuiltInEngineUnderAKeywordOfItsOwnIsNoSecondOfCrasEngines() {
        // Google's keyword set to "g" on Chromium's page: Chromium keeps the row's built-in id (prepopulate_id 1) and its
        // template, {google:baseURL}, which has no site to read, so only that id says the profile holds Google.
        var g = E.google
        g.keyword = "g"
        g.safeForAutoreplace = false
        let rest = ["duckduckgo.com", "bing.com", "search.brave.com", "kagi.com", "ecosia.org", "startpage.com"]
        #expect(ChromiumSearchEngine.settingsChoices(builtIn: [g, E.duck], current: g).map(\.keyword) == ["g"] + rest)
        #expect(ChromiumSearchEngine.spaceChoices(among: [g, E.duck]).map(\.keyword) == ["g"] + rest)
        // The bar: "g" takes Tab to Google, and no second Google takes it on google.com.
        let keywords = ChromiumSearchEngine.withCrasOwnKeywords([g, E.duck])
        #expect(keywords.map(\.keyword) == ["g"] + rest)
        #expect(SiteSearch.match("g", completion: nil, keywords: keywords)?.name == "Google")
    }

    @Test func aProfilesOwnKeywordWinsAndARowOfCrasEngineGivesWay() throws {
        var gh = try added("https://github.com/search?q=%s")
        gh.keyword = "gh"
        // The profile has its own "gh", added on chrome://settings/searchEngines: Chromium's keyword wins.
        let own = ChromiumSearchEngine(id: 51, name: "GitHub code", keyword: "gh", url: "https://github.com/search?type=code&q={searchTerms}")
        #expect(CustomSearchEngine.joined([E.google, own], [gh]) == [E.google, own])
        // An inactive site Chromium added while browsing doesn't hold a keyword.
        let auto = ChromiumSearchEngine(id: 52, name: "GitHub", keyword: "gh", url: "https://github.com/search?q={searchTerms}",
                                        safeForAutoreplace: true, isActive: 0)
        #expect(CustomSearchEngine.joined([auto], [gh]).last == gh.chromium)
        // The row Chromium made when a profile picked it, with the keyword it had then, gives way to the engine as it is now.
        var then = gh.chromium
        then.id = 60
        then.keyword = "github.com"
        #expect(CustomSearchEngine.joined([E.google, then], [gh]) == [E.google, gh.chromium])
    }

    @Test func thePencilChangesTheNameAndTheKeyword() throws {
        let gh = try added("https://github.com/search?q=%s")
        let wiki = try added("https://en.wikipedia.org/w/index.php?search=%s")
        let list = [gh, wiki]
        let edited = try CustomSearchEngine.editing(list, id: gh.id, name: " Code ", keyword: " gh ").get()
        #expect((edited[0].name, edited[0].keyword, edited[0].address) == ("Code", "gh", gh.address))
        #expect(edited[1] == wiki)
        #expect(CustomSearchEngine.editing(list, id: gh.id, name: "  ", keyword: "gh") == .failure(.noName))
        #expect(CustomSearchEngine.editing(list, id: gh.id, name: "Code", keyword: "") == .failure(.badKeyword))
        #expect(CustomSearchEngine.editing(list, id: gh.id, name: "Code", keyword: "g h") == .failure(.badKeyword))
        #expect(CustomSearchEngine.editing(list, id: gh.id, name: "Code", keyword: "g/h") == .failure(.badKeyword))
        #expect(CustomSearchEngine.editing(list, id: gh.id, name: "Code", keyword: "EN.wikipedia.org") == .failure(.keywordTaken("Wikipedia")))
        // A profile's own engine holds its keyword; the row Chromium made for this engine doesn't.
        #expect(CustomSearchEngine.editing(list, id: gh.id, name: "Code", keyword: "wda", others: [E.wiki]) == .failure(.keywordTaken("Wikipedia DA")))
        var row = gh.chromium
        row.keyword = "gh"
        #expect((try? CustomSearchEngine.editing(list, id: gh.id, name: "Code", keyword: "gh", others: [row]).get()) != nil)
        // An engine no longer in the list: nothing to change.
        #expect(CustomSearchEngine.editing(list, id: UUID(), name: "Code", keyword: "gh") == .success(list))
    }

    @Test func oneListForTheWholeAppIsSavedWithTheSettings() throws {
        var settings = AppSettings()
        #expect(settings.customSearchEngines.isEmpty)
        let gh = try settings.addSearchEngine("github.com/search?q=%s").get()
        let again = settings.addSearchEngine("github.com/search?q=%s")
        let noQuery = settings.addSearchEngine("github.com")
        #expect(again == .failure(.alreadyAdded("GitHub")) && noQuery == .failure(.noQuery))
        let renamed = settings.editSearchEngine(gh.id, name: "GitHub", keyword: "gh")
        let unnamed = settings.editSearchEngine(gh.id, name: "", keyword: "gh")
        #expect(renamed == nil && unnamed == .noName)
        let wiki = try settings.addSearchEngine("en.wikipedia.org/w/index.php?search=%s").get()
        #expect(settings.customSearchEngines.map(\.keyword) == ["gh", "en.wikipedia.org"])
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.customSearchEngines == settings.customSearchEngines)
        settings.removeSearchEngine(wiki.id)
        #expect(settings.customSearchEngines.map(\.id) == [gh.id])
        // Settings saved before the list load with none.
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"searchEngine":"duckduckgo"}"#.utf8))
        #expect(older.customSearchEngines.isEmpty && older.searchEngine == .duckduckgo)
        // A list is the person's own sites: never in a usage report.
        #expect(UsageStats.unreportedSettings.contains("customSearchEngines"))
        #expect(UsageStats.changedSettings(settings)["customSearchEngines"] == nil)
    }

    @Test func everyProfilesMenuOffersTheListAfterCrasOwnEngines() throws {
        let gh = try added("https://github.com/search?q=%s")
        // The engine itself is the address of DuckDuckGo: Chromium's row is offered, not a second one.
        let duck = try added("https://duckduckgo.com/?q=%s")
        let list = ChromiumSearchEngine.settingsChoices(builtIn: [E.google, E.duck], custom: [gh, duck], current: E.google)
        #expect(list.map(\.keyword) == ["google.com", "duckduckgo.com", "bing.com", "search.brave.com", "kagi.com", "ecosia.org",
                                        "startpage.com", "github.com"])
        // Picked as a profile's default, it keeps its place.
        let picked = ChromiumSearchEngine.settingsChoices(builtIn: [E.google], custom: [gh], current: gh.chromium)
        #expect(picked.first == E.google && picked.last == gh.chromium && picked.filter { $0.keyword == "github.com" }.count == 1)
        // A space's Search Engine menu takes it from the profile's keywords, as joined.
        #expect(ChromiumSearchEngine.spaceChoices(among: CustomSearchEngine.joined([E.google, E.duck], [gh])).contains(gh.chromium))
    }

    @Test func theDefaultListHasTheSixEnginesWhereChromiumsListLacksThem() {
        let six = ["google.com", "duckduckgo.com", "bing.com", "search.brave.com", "kagi.com", "ecosia.org"]
        #expect(Array(SearchEngine.beyondChromium.map { ChromiumSearchEngine($0).keyword }.prefix(6)) == six)
        // A country whose list has Brave and Ecosia (Chromium's own rows): each is offered once.
        let brave = ChromiumSearchEngine(id: 20, name: "Brave", keyword: "search.brave.com", url: "https://search.brave.com/search?q={searchTerms}&source=desktop",
                                         prepopulateID: 109, safeForAutoreplace: true, isActive: 0)
        let ecosia = ChromiumSearchEngine(id: 21, name: "Ecosia", keyword: "eco", url: "https://www.ecosia.org/search?q={searchTerms}&addon=chrome",
                                          prepopulateID: 101, safeForAutoreplace: true, isActive: 0)
        let list = ChromiumSearchEngine.settingsChoices(builtIn: [E.google, brave, ecosia], current: E.google)
        #expect(list.map(\.keyword) == ["google.com", "search.brave.com", "eco", "duckduckgo.com", "bing.com", "kagi.com", "startpage.com"])
        // Brave and Ecosia search and suggest at their own addresses.
        #expect(ChromiumSearchEngine(.brave).searchURL("a b") == "https://search.brave.com/search?q=a%20b")
        #expect(ChromiumSearchEngine(.brave).suggestURL("a b")?.absoluteString == "https://search.brave.com/api/suggest?q=a%20b")
        #expect(ChromiumSearchEngine(.ecosia).searchURL("a b") == "https://www.ecosia.org/search?q=a%20b")
        #expect(ChromiumSearchEngine(.ecosia).suggestURL("a b")?.absoluteString == "https://ac.ecosia.org/autocomplete?q=a%20b&type=list")
        // Picked on Default's card, Cra's own setting follows by keyword, as SearchEngines.setDefault looks it up.
        #expect(SearchEngine.allCases.first { ChromiumSearchEngine($0).keyword == "search.brave.com" } == .brave)
    }
}
