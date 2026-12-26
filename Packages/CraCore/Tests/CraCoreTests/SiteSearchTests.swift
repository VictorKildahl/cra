import CraCore
import Foundation
import Testing

/// Chromium's search engines in the command bar: its default searches what is typed, and its
/// keywords take Tab next to Arc's sites (reported on X, 2 Nov 2026).
struct SiteSearchTests {
    /// Arc's own sites search for exactly what is typed, as its Chromium keywords did: "c++" went out as "c++", which a
    /// site reads as "c" and two spaces, and a "?" in the words ended them on Maps and Spotify, whose words are in the path.
    @Test func arcsSitesKeepThePlusAndTheQuestionMark() throws {
        for site in SiteSearch.all + [ChatGPTCommandBar.site] {
            let address = site.searchURL("c++ who? a&b #1")
            #expect(address.contains("c%2B%2B%20who%3F%20a%26b%20%231") || address.contains("c++%20who%3F%20a&b%20%231"), "\(site.name): \(address)")
        }
        func url(_ host: String, _ words: String) throws -> String { try #require(SiteSearch.all.first { $0.host == host }).searchURL(words) }
        #expect(try url("youtube.com", "c++") == "https://www.youtube.com/results?search_query=c%2B%2B")
        #expect(try url("spotify.com", "who?") == "https://open.spotify.com/search/who%3F")
        #expect(try url("mail.google.com", "a+b") == "https://mail.google.com/mail/u/0/#search/a%2Bb")
        #expect(try url("github.com", "swift testing") == "https://github.com/search?q=swift%20testing")
    }

    @Test func suggestionTemplateKeepsEscapesInSearchTerms() {
        let engine = ChromiumSearchEngine(name: "Shop", keyword: "shop", url: "https://example.org/?q={searchTerms}",
                                          suggestURL: "https://example.org/suggest?type[]=item&q={searchTerms}")
        #expect(engine.suggestURL("A & B%20")?.absoluteString == "https://example.org/suggest?type%5B%5D=item&q=A%20%26%20B%2520")
    }

    /// Rows as Chromium 156 keeps them in Web Data (Cra's own profile, 3 Nov 2026).
    static let google = ChromiumSearchEngine(
        id: 9, name: "Google", keyword: "google.com",
        url: "{google:baseURL}search?q={searchTerms}&{google:RLZ}{google:originalQueryForSuggestion}{google:assistedQueryStats}{google:searchFieldtrialParameter}{google:language}{google:prefetchSource}{google:searchClient}{google:sourceId}{google:searchSource}{google:contextualSearchVersion}ie={inputEncoding}",
        suggestURL: "{google:baseSuggestURL}{google:suggestPath}?{google:searchFieldtrialParameter}client={google:suggestClient}&gs_ri={google:suggestRid}&xssi=t&q={searchTerms}&{google:inputType}sugkey={google:suggestAPIKeyParameter}",
        prepopulateID: 1, safeForAutoreplace: true, isActive: 0, syncGUID: "485bf7d3-0215-45af-87dc-538868000001")
    static let yahoo = ChromiumSearchEngine(
        id: 5, name: "Yahoo Search", keyword: "dk.yahoo.com", url: "https://dk.search.yahoo.com/search{google:pathWildcard}?ei={inputEncoding}&p={searchTerms}",
        prepopulateID: 2, safeForAutoreplace: true, isActive: 0)
    static let duck = ChromiumSearchEngine(
        id: 6, name: "DuckDuckGo", keyword: "duckduckgo.com", url: "https://duckduckgo.com/?q={searchTerms}",
        suggestURL: "https://duckduckgo.com/ac/?q={searchTerms}&type=list", prepopulateID: 92, safeForAutoreplace: true, isActive: 0)
    /// Added by Chromium while browsing YouTube: inactive, so no Tab.
    static let autoYouTube = ChromiumSearchEngine(
        id: 16, name: "YouTube", keyword: "youtube.com", url: "https://www.youtube.com/results?search_query={searchTerms}&page={startPage?}&utm_source=opensearch",
        safeForAutoreplace: true, isActive: 0)
    static let history = ChromiumSearchEngine(id: 11, name: "History", keyword: "@history", url: "chrome://history/?q={searchTerms}",
                                              safeForAutoreplace: true, isActive: 1, starterPackID: 2)
    /// Added on the settings page.
    static let wiki = ChromiumSearchEngine(id: 30, name: "Wikipedia DA", keyword: "wda", url: "https://da.wikipedia.org/w/index.php?search={searchTerms}")

    @Test func googleExpandsWithoutTheOmniboxState() {
        #expect(Self.google.searchURL("hello world") == "https://www.google.com/search?q=hello%20world&ie=UTF-8")
        // The plain endpoint, not the XSSI-guarded omnibox one.
        #expect(Self.google.suggestURL("a&b")?.absoluteString == "https://www.google.com/complete/search?client=chrome&ie=utf-8&oe=utf-8&q=a%26b")
    }

    @Test func otherTemplates() {
        #expect(Self.yahoo.searchURL("ø") == "https://dk.search.yahoo.com/search?ei=UTF-8&p=%C3%B8")
        #expect(Self.duck.suggestURL("c++")?.absoluteString == "https://duckduckgo.com/ac/?q=c%2B%2B&type=list")
        #expect(Self.autoYouTube.searchURL("lofi") == "https://www.youtube.com/results?search_query=lofi&utm_source=opensearch")
        #expect(ChromiumSearchEngine.expand("https://e.example/?q={searchTerms}&mkt={language}#top", query: "x", language: "da") == "https://e.example/?q=x&mkt=da#top")
        #expect(Self.wiki.suggestURL("x") == nil)
    }

    @Test func emptySiteSearchOpensTheHomePage() {
        #expect(SiteSearch.match("you", completion: nil)?.homeURL == "https://youtube.com/")
        #expect(SiteSearch.match("maps", completion: nil)?.homeURL == "https://maps.google.com/")
        let linkedin = ChromiumSearchEngine(name: "LinkedIn", keyword: "li", url: "https://www.linkedin.com/search/results/all/?keywords={searchTerms}")
        #expect(SiteSearch.match("li", completion: nil, keywords: [linkedin])?.homeURL == "https://www.linkedin.com/")
        #expect(SiteSearch(Self.google).homeURL == "https://www.google.com/")
        #expect(SiteSearch(Self.history).homeURL == nil)
    }

    @Test func whichKeywordsTakeTab() {
        #expect(Self.google.takesTab && Self.duck.takesTab && Self.wiki.takesTab)
        #expect(!Self.autoYouTube.takesTab && !Self.history.takesTab)
        var activated = Self.autoYouTube
        activated.isActive = 1
        #expect(activated.takesTab)
        var deactivated = Self.wiki
        deactivated.isActive = 2
        #expect(!deactivated.takesTab)
    }

    /// Arc's "New ChatGPT Message" (⌥⌘G) is a cloud AI partner Cra leaves out (docs/arc-parity.md); a site search
    /// added on chrome://settings/searchEngines does the same from ⌘T: its shortcut, Tab, the message, Return opens
    /// ChatGPT with it. What the reply on #828 tells people to set up.
    @Test(.bug("https://github.com/crabrowser/cra/issues/828"))
    func anAddedChatSiteSearchTakesTabAndCarriesTheMessage() {
        let chatGPT = ChromiumSearchEngine(id: 31, name: "ChatGPT", keyword: "gpt", url: "https://chatgpt.com/?q={searchTerms}")
        #expect(chatGPT.takesTab)
        let scope = SiteSearch.match("gpt", completion: "github.com", keywords: [Self.google, chatGPT])
        #expect(scope?.name == "ChatGPT")
        #expect(scope?.searchURL("Plan a trip to Rome & Florence?") == "https://chatgpt.com/?q=Plan%20a%20trip%20to%20Rome%20%26%20Florence%3F")
    }

    /// #854's own list, added on Chromium's page (Settings ▸ Profiles ▸ Search Settings…, which stores `%s` as
    /// `{searchTerms}`): each short keyword scopes the bar to its engine, a one-letter one included, and the search
    /// goes to its URL. Arc takes Tab only (its space trigger is off, docs/arc-reverse-engineering.md), so a
    /// keyword with a space after it is a search of the words, not a scope. An added engine made the default
    /// searches what's typed, as Brave Search does here.
    @Test(.bug("https://github.com/crabrowser/cra/issues/854"))
    func addedEnginesTakeTheirKeywordsAndCanBeTheDefault() {
        let github = ChromiumSearchEngine(id: 40, name: "GitHub", keyword: "gh", url: "https://github.com/search?q={searchTerms}")
        let youtube = ChromiumSearchEngine(id: 41, name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={searchTerms}")
        let wikipedia = ChromiumSearchEngine(id: 42, name: "Wikipedia", keyword: "w", url: "https://en.wikipedia.org/w/index.php?search={searchTerms}")
        let brave = ChromiumSearchEngine(id: 43, name: "Brave Search", keyword: "br", url: "https://search.brave.com/search?q={searchTerms}")
        let added = [Self.google, github, youtube, wikipedia, brave]
        #expect(added.allSatisfy { $0.takesTab })

        let gh = SiteSearch.match("gh", completion: "github.com", keywords: added)
        #expect(gh?.name == "GitHub")
        #expect(gh?.searchURL("swift testing") == "https://github.com/search?q=swift%20testing")
        #expect(gh?.color == "#743FC7")   // GitHub's pill, as Arc keys it on the URL
        #expect(SiteSearch.match("yt", completion: nil, keywords: added)?.searchURL("lofi") == "https://www.youtube.com/results?search_query=lofi")
        #expect(SiteSearch.match("w", completion: nil, keywords: added)?.name == "Wikipedia")
        #expect(SiteSearch.match("br", completion: nil, keywords: added)?.name == "Brave Search")
        #expect(SiteSearch.match("GH", completion: nil, keywords: added)?.name == "GitHub")

        // Tab, not Space.
        #expect(SiteSearch.match("gh ", completion: nil, keywords: added) == nil)
        #expect(SiteSearch.match("gh swift", completion: nil, keywords: added) == nil)

        // Picked as the default on that page (Chromium's pref), the bar's plain search goes to it.
        let picked = ChromiumSearchEngine(templateURLData: brave.templateURLData)
        #expect(picked?.searchURL("privacy browser") == "https://search.brave.com/search?q=privacy%20browser")
    }

    @Test func keywordsAroundArcsSites() {
        let keywords = [Self.google, Self.duck, Self.autoYouTube, Self.history, Self.wiki]
        // Typed out in full: the keyword, before Arc's sites ("goo" for a Google edited to that).
        var edited = Self.google
        edited.keyword = "goo"
        edited.safeForAutoreplace = false
        #expect(SiteSearch.match("goo", completion: nil, keywords: [edited])?.name == "Google")
        #expect(SiteSearch.match("wda", completion: nil, keywords: keywords)?.url == Self.wiki.url)
        // Arc's sites first for what only starts a host; Chromium's next, from two letters on.
        #expect(SiteSearch.match("you", completion: nil, keywords: keywords)?.color == "#FF0000")
        #expect(SiteSearch.match("duck", completion: nil, keywords: keywords)?.name == "DuckDuckGo")
        let kagi = ChromiumSearchEngine(.kagi)
        #expect(SiteSearch.match("k", completion: nil, keywords: [kagi]) == nil)
        #expect(SiteSearch.match("ka", completion: nil, keywords: [kagi])?.name == "Kagi")
        #expect(SiteSearch.match("@hist", completion: nil, keywords: keywords) == nil)
        #expect(SiteSearch.match("duck", completion: nil, keywords: [])?.name == nil)
        #expect(SiteSearch(Self.wiki).searchURL("a b") == "https://da.wikipedia.org/w/index.php?search=a%20b")
    }

    @Test func shortcutsUseTheirSearchDestinationsColor() {
        var youtube = Self.autoYouTube
        youtube.isActive = 1
        youtube.keyword = "yt"
        let alias = SiteSearch.match("yt", completion: nil, keywords: [youtube])
        #expect(alias?.color == "#FF0000")
        #expect(alias?.searchURL("c++") == "https://www.youtube.com/results?search_query=c%2B%2B&utm_source=opensearch")
        #expect(SiteSearch.match("youtube.com", completion: nil, keywords: [youtube])?.color == alias?.color)
        #expect(SiteSearch(Self.wiki).color == "#FFA500")

        let spotify = ChromiumSearchEngine(name: "Spotify", keyword: "sp", url: "https://open.spotify.com/search/{searchTerms}")
        #expect(SiteSearch(spotify).color == "#1DB954")
        let unrelated = ChromiumSearchEngine(name: "YouTube", keyword: "youtube.com", url: "https://notyoutube.com/?q={searchTerms}")
        #expect(SiteSearch(unrelated).color == nil)
        let proxied = ChromiumSearchEngine(name: "Other", keyword: "proxy", url: "https://example.com/?url=https://youtube.com&q={searchTerms}")
        #expect(SiteSearch(proxied).color == nil)
    }

    /// Arc's Site Search (romainherubel, #1478, with Arc's YouTube picture): typing the start of a site and pressing Tab
    /// scopes the bar to it, the pill in the site's colour, and the search goes to the site's own results. A site search
    /// added on chrome://settings/searchEngines ▸ Site search takes Tab by its shortcut the same way, as in Arc.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1478"))
    func arcsSiteSearchTakesTab() {
        let youtube = SiteSearch.match("youtube", completion: nil)
        #expect(youtube?.name == "YouTube" && youtube?.color == "#FF0000")
        #expect(youtube?.hint == "Search YouTube")
        #expect(youtube?.searchURL("Yaeji - With a Hammer") == "https://www.youtube.com/results?search_query=Yaeji%20-%20With%20a%20Hammer")
        #expect(SiteSearch.match("you", completion: nil)?.name == "YouTube")
        let added = SiteSearch.match("wda", completion: nil, keywords: [Self.wiki])
        #expect(added?.name == "Wikipedia DA")
        #expect(added?.searchURL("Arc") == "https://da.wikipedia.org/w/index.php?search=Arc")
    }

    /// Arc's own list keeps its `%s` URLs.
    @Test func arcsSitesStillSearch() {
        #expect(SiteSearch.match("twit", completion: "twitch.tv")?.host == "twitter.com")
        #expect(SiteSearch.match("gm", completion: nil) == nil)
        #expect(SiteSearch.all.first { $0.name == "YouTube" }?.searchURL("a&b") == "https://www.youtube.com/results?search_query=a%26b")
    }

    /// Settings ▸ Profiles ▸ Site shortcuts: Amazon on amazon.de. The start of either host offers it, with its name and
    /// colour, and both the search and the home page are the new address's. A keyword typed in full still wins.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2190"))
    func aBuiltInSiteTakesAnotherAddress() throws {
        var settings = AppSettings()
        #expect(settings.siteSearchAddresses.isEmpty && SiteSearch.sites(addresses: [:]) == SiteSearch.all)
        let problem = settings.setSiteSearchAddress(" www.amazon.de/s?k=%s ", forHost: "amazon.com")
        #expect(problem == nil && settings.siteSearchAddresses == ["amazon.com": "https://www.amazon.de/s?k=%s"])

        let sites = ChatGPTCommandBar.sites(enabled: true, among: SiteSearch.sites(addresses: settings.siteSearchAddresses))
        for (typed, completion) in [("amazon", nil), ("amazon.com", nil), ("amazon.de", nil), ("amaz", "amazon.de")] as [(String, String?)] {
            let site = try #require(SiteSearch.match(typed, completion: completion, sites: sites), "\(typed)")
            #expect(site.name == "Amazon" && site.color == "#FF9900")
            #expect(site.searchURL("c++ {a}") == "https://www.amazon.de/s?k=c%2B%2B%20%7Ba%7D")
            #expect(site.homeURL == "https://www.amazon.de/")
            #expect(SiteSearchHistory(site)?.words(in: "https://www.amazon.de/s?k=lamp") == "lamp")
        }
        #expect(sites.filter { $0.name != "Amazon" } == SiteSearch.all.filter { $0.name != "Amazon" } + [ChatGPTCommandBar.site])

        let own = ChromiumSearchEngine(name: "Mine", keyword: "amazon", url: "https://www.amazon.fr/s?k={searchTerms}")
        #expect(SiteSearch.match("amazon", completion: nil, keywords: [own], sites: sites)?.name == "Mine")

        // A new host comes after every site's own: "g" is still GitHub's with Maps on google.de.
        settings.setSiteSearchAddress("https://www.google.de/maps/search/%s", forHost: "maps.google.com")
        let moved = SiteSearch.sites(addresses: settings.siteSearchAddresses)
        #expect(SiteSearch.match("g", completion: nil, sites: moved)?.name == "GitHub")
        #expect(SiteSearch.match("google.de", completion: nil, sites: moved)?.name == "Google Maps")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/2190"))
    func aBuiltInSitesAddressIsCheckedSavedAndReset() throws {
        var settings = AppSettings()
        settings.setSiteSearchAddress("https://www.amazon.de/s?k=%s", forHost: "amazon.com")
        let noQuery = settings.setSiteSearchAddress("https://www.amazon.fr/", forHost: "amazon.com")
        let noWebAddress = settings.setSiteSearchAddress("ftp://amazon.fr/%s", forHost: "amazon.com")
        #expect(noQuery == .noQuery && noWebAddress == .notAnAddress)
        #expect(settings.siteSearchAddresses == ["amazon.com": "https://www.amazon.de/s?k=%s"])

        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.siteSearchAddresses == settings.siteSearchAddresses)
        #expect(AppSettings().applyingSynced(settings.forSync()).siteSearchAddresses == settings.siteSearchAddresses)
        #expect(UsageStats.unreportedSettings.contains("siteSearchAddresses"))
        // Settings from before, a value of another kind, and a saved address that searches nothing.
        for json in ["{}", #"{"siteSearchAddresses":3}"#] {
            #expect(try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)).siteSearchAddresses.isEmpty)
        }
        #expect(SiteSearch.sites(addresses: ["amazon.com": "https://www.amazon.de/", "gone.example": "https://gone.example/%s"]) == SiteSearch.all)

        // Its own address typed back is the default, as Reset is.
        settings.setSiteSearchAddress("https://www.amazon.com/s?k=%s", forHost: "amazon.com")
        #expect(settings == AppSettings())
        #expect(SiteSearch.match("amazon", completion: nil, sites: SiteSearch.sites(addresses: settings.siteSearchAddresses))?.homeURL == "https://amazon.com/")
    }

    /// The pref Chromium keeps the default in, read and written in its own keys.
    @Test func defaultEnginePref() throws {
        let mirrored: [String: Any] = ["id": "9", "short_name": "Google", "keyword": "google.com", "url": Self.google.url,
                                       "suggestions_url": Self.google.suggestURL, "prepopulate_id": 1, "safe_for_autoreplace": true,
                                       "is_active": 0, "starter_pack_id": 0, "synced_guid": Self.google.syncGUID]
        #expect(ChromiumSearchEngine(templateURLData: mirrored) == Self.google)
        #expect(ChromiumSearchEngine(templateURLData: [:]) == nil)
        let data = Self.duck.templateURLData
        #expect(data["synced_guid"] == nil && data["id"] as? String == "6" && data["prepopulate_id"] as? Int == 92)
        let json = try JSONSerialization.data(withJSONObject: data)
        let back = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(ChromiumSearchEngine(templateURLData: back) == Self.duck)
    }

    /// Cra's older engine setting moves to Chromium as its built-in row, or as an engine of its own.
    @Test func migratingCrasSetting() {
        let rows = [Self.google, Self.duck]
        #expect(ChromiumSearchEngine.migrating(.duckduckgo, among: rows) == Self.duck)
        #expect(ChromiumSearchEngine.migrating(.bing, among: rows).url == "https://www.bing.com/search?q={searchTerms}")
        let kagi = ChromiumSearchEngine.migrating(.kagi, among: rows)
        #expect(kagi.keyword == "kagi.com" && !kagi.isBuiltIn && kagi.searchURL("x") == "https://kagi.com/search?q=x")
        #expect(ChromiumSearchEngine(.google).searchURL("x") == "https://www.google.com/search?q=x&ie=UTF-8")
    }
}

/// A site search whose address takes the words in its path (XQ-Gang, #1777): Chromium escapes the terms there as a path,
/// so a slash stays a slash and "github.com/%s" with "VictorKildahl/cra" opens the repository, as in Arc. Cra escaped them
/// as a query value everywhere, and GitHub answered VictorKildahl%2Fcra with a 404.
struct SiteSearchPathTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1777"))
    func wordsInThePathKeepTheirSlashes() {
        let github = ChromiumSearchEngine(name: "GitHub path", keyword: "ghp", url: "https://github.com/{searchTerms}")
        #expect(github.searchURL("VictorKildahl/cra") == "https://github.com/VictorKildahl/cra")
        // What Chromium's path escaping still escapes: spaces, ?, #, %, : and the rest of its set.
        #expect(github.searchURL("a b?c#d%e:f") == "https://github.com/a%20b%3Fc%23d%25e%3Af")
        #expect(github.searchURL("æ") == "https://github.com/%C3%A6")
        // In the query, a slash is escaped as before.
        let search = ChromiumSearchEngine(name: "GitHub", keyword: "gh", url: "https://github.com/search?q={searchTerms}")
        #expect(search.searchURL("VictorKildahl/cra") == "https://github.com/search?q=VictorKildahl%2Fcra")
        let fragment = ChromiumSearchEngine(name: "Docs", keyword: "d", url: "https://docs.example/#{searchTerms}")
        #expect(fragment.searchURL("a/b") == "https://docs.example/#a%2Fb")
    }
}

/// A site search whose address takes no search terms is a shortcut to that address, as in Chromium's omnibox
/// (KeywordProvider) and so Arc: its keyword typed out in full opens the address on Return, it never scopes the bar
/// on Tab, and with words after it, it's no shortcut and the words are searched. Cra scoped the bar to it, where Return
/// on nothing typed did nothing (XQ-Gang, #1777).
@Suite struct KeywordShortcutTests {
    static let repo = ChromiumSearchEngine(id: 50, name: "Cra repo", keyword: "ghcra", url: "https://github.com/VictorKildahl/cra")
    static let search = ChromiumSearchEngine(id: 51, name: "GitHub", keyword: "gh", url: "https://github.com/search?q={searchTerms}")

    @Test(.bug("https://github.com/crabrowser/cra/issues/1785"))
    func aKeywordWithoutSearchTermsOpensItsAddress() {
        let keywords = [SiteSearchTests.google, Self.repo, Self.search]
        #expect(!Self.repo.supportsReplacement && Self.search.supportsReplacement)
        #expect(ChromiumSearchEngine.shortcut(for: "ghcra", among: keywords) == Self.repo)
        #expect(ChromiumSearchEngine.shortcut(for: "GHCRA", among: keywords) == Self.repo)
        #expect(ChromiumSearchEngine.shortcut(for: "www.ghcra", among: keywords) == Self.repo)
        // Started, with words after it, or a keyword that takes search terms: no shortcut.
        #expect(ChromiumSearchEngine.shortcut(for: "ghcr", among: keywords) == nil)
        #expect(ChromiumSearchEngine.shortcut(for: "ghcra issues", among: keywords) == nil)
        #expect(ChromiumSearchEngine.shortcut(for: "gh", among: keywords) == nil)
        // Deactivated on the settings page, or one Chromium added by itself and nobody activated: no shortcut.
        var off = Self.repo
        off.isActive = 2
        #expect(ChromiumSearchEngine.shortcut(for: "ghcra", among: [off]) == nil)
        var auto = Self.repo
        auto.isActive = 0
        auto.safeForAutoreplace = true
        #expect(ChromiumSearchEngine.shortcut(for: "ghcra", among: [auto]) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1785"))
    func aKeywordWithoutSearchTermsTakesNoTab() {
        let keywords = [SiteSearchTests.google, Self.repo, Self.search]
        #expect(!Self.repo.takesTab)
        #expect(SiteSearch.match("ghcra", completion: nil, keywords: keywords) == nil)
        #expect(SiteSearch.spaceMatch(before: "ghcra", after: "ghcra ", typed: true, keywords: keywords, spaceTriggers: true) == nil)
        // A keyword that takes search terms still does.
        #expect(SiteSearch.match("gh", completion: nil, keywords: keywords)?.name == "GitHub")
    }
}

/// Completions from `TypedCompletion.lead` and `SuggestionEngine.inlineCompletion` carry
/// `CommandBarDedupe.completionAddress`, which keeps ports, paths, queries, fragments, and
/// (when the query starts with `www.`) a leading `www.`. `SiteSearch.match` must compare
/// against the normalized bare host so the completed site wins over earlier prefix matches.
@Suite struct SiteSearchCompletionTests {
    @Test func pathQueryAndFragmentCompletionsPickTheirSite() {
        #expect(SiteSearch.match("m", completion: "maps.google.com/maps/@37.7,-122.4")?.host == "maps.google.com")
        #expect(SiteSearch.match("d", completion: "docs.google.com/document/d/123")?.host == "docs.google.com")
        #expect(SiteSearch.match("d", completion: "dropbox.com/home?foo=1")?.host == "dropbox.com")
        #expect(SiteSearch.match("d", completion: "dropbox.com#frag")?.host == "dropbox.com")
        // A nested `://` in path, query, or fragment must not confuse scheme detection.
        #expect(SiteSearch.match("d", completion: "docs.google.com/viewer?url=https://drive.google.com/file")?.host == "docs.google.com")
        #expect(SiteSearch.match("d", completion: "docs.google.com?next=https://drive.google.com")?.host == "docs.google.com")
        #expect(SiteSearch.match("d", completion: "docs.google.com#https://drive.google.com")?.host == "docs.google.com")
    }

    @Test func schemeWWWCaseTrailingSlashAndPortAreNormalized() {
        #expect(SiteSearch.match("d", completion: "www.docs.google.com/document/d/123")?.host == "docs.google.com")
        #expect(SiteSearch.match("m", completion: "https://maps.google.com/maps?q=a")?.host == "maps.google.com")
        #expect(SiteSearch.match("m", completion: "HTTPS://WWW.MAPS.GOOGLE.COM/maps")?.host == "maps.google.com")
        #expect(SiteSearch.match("www.you", completion: "www.youtube.com")?.host == "youtube.com")
        #expect(SiteSearch.match("www.m", completion: "www.maps.google.com/maps")?.host == "maps.google.com")
        #expect(SiteSearch.match("y", completion: "www.youtube.com")?.host == "youtube.com")
        #expect(SiteSearch.match("m", completion: "maps.google.com/")?.host == "maps.google.com")
        #expect(SiteSearch.match("m", completion: "maps.google.com:8080/maps")?.host == "maps.google.com")
        #expect(SiteSearch.match("m", completion: "http://www.maps.google.com:8443/maps?q=1#top")?.host == "maps.google.com")
    }

    @Test func fallbackAndPriorityRulesHoldForCompletedURLs() {
        // Non-site completion with path still falls back to prefix match.
        #expect(SiteSearch.match("twit", completion: "twitch.tv/directory")?.host == "twitter.com")
        #expect(SiteSearch.match("d", completion: "developers.apple.com/documentation")?.host == "drive.google.com")

        // A completion whose host does not start with `t` never hijacks.
        #expect(SiteSearch.match("d", completion: "maps.google.com/foo")?.host == "drive.google.com")
        #expect(SiteSearch.match("d", completion: "maps.google.com/drive")?.host == "drive.google.com")

        // Exact keyword match still beats the completed site.
        let gh = ChromiumSearchEngine(id: 60, name: "Custom GitHub", keyword: "gh", url: "https://custom.example/?q={searchTerms}")
        #expect(SiteSearch.match("gh", completion: "github.com/org/repo", keywords: [gh])?.name == "Custom GitHub")
        let customM = ChromiumSearchEngine(id: 61, name: "My Maps", keyword: "m", url: "https://custom-maps.example/?q={searchTerms}")
        #expect(SiteSearch.match("m", completion: "maps.google.com/maps", keywords: [customM])?.name == "My Maps")
    }

    @Test func emptyWeirdAndNonWebCompletionsFallBackSafely() {
        let weird: [String] = [
            "",
            "   ",
            "www.",
            "https://",
            "ftp://docs.google.com/foo",
            "chrome://settings",
            "about:blank",
            "//docs.google.com/foo",
            "docs.google.com@evil.com/foo",
            "docs.google.com\t/foo",
            "https:docs.google.com/foo",
            "docs.google.com\\@evil.com",
            "example.com/?next=https://docs.google.com",
            "example.com#https://docs.google.com",
        ]
        for completion in weird {
            #expect(SiteSearch.match("d", completion: completion)?.host == "drive.google.com", "\(String(reflecting: completion))")
        }
        // Userinfo before `@` is ignored in favor of the actual host.
        #expect(SiteSearch.match("m", completion: "evil.com@maps.google.com/foo")?.host == "maps.google.com")
    }
}
