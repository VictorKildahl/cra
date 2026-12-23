import CraCore
import Foundation
import Testing

/// Past searches under the typed row of a site search (#2478, not in Arc), off unless switched on.
struct SiteSearchHistoryTests {
    private static func site(_ host: String) throws -> SiteSearch { try #require(SiteSearch.all.first { $0.host == host }) }
    private static func custom(_ url: String) -> SiteSearch { SiteSearch(name: "Docs", host: "docs", url: url, color: nil) }
    private static func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86400) }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func readsTheWordsBackFromTheSitesOwnSearchAddress() throws {
        let github = try #require(SiteSearchHistory(Self.site("github.com")))
        #expect(github.words(in: "https://github.com/search?q=swift+testing&type=repositories") == "swift testing")
        #expect(github.words(in: "https://www.github.com/search?type=code&q=c%2B%2B%20map") == "c++ map")
        // The site's other pages, other sites and an empty search aren't searches on it.
        #expect(github.words(in: "https://github.com/crabrowser/cra/issues?q=swift") == nil)
        #expect(github.words(in: "https://github.community/search?q=swift") == nil)
        #expect(github.words(in: "https://example.com/?u=https://github.com/search?q=swift") == nil)
        #expect(github.words(in: "https://github.com/search?q=") == nil)
        // Words in the path and after the #.
        #expect(try #require(SiteSearchHistory(Self.site("spotify.com"))).words(in: "https://open.spotify.com/search/daft%20punk/albums") == "daft punk")
        #expect(try #require(SiteSearchHistory(Self.site("mail.google.com"))).words(in: "https://mail.google.com/mail/u/0/#search/invoice+may/FMfcg") == "invoice may")
        // Chromium's own template, as chrome://settings/searchEngines keeps it.
        let own = SiteSearch(ChromiumSearchEngine(name: "Tracker", keyword: "tr", url: "https://tracker.test/find?lang={language}&text={searchTerms}"))
        #expect(try #require(SiteSearchHistory(own)).words(in: "https://tracker.test/find?lang=da&text=login") == "login")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func everySiteOfArcsReadsItsOwnSearches() {
        for site in SiteSearch.all {
            #expect(SiteSearchHistory(site)?.words(in: site.searchURL("night train")) == "night train", "\(site.name)")
        }
    }

    /// "https://github.com/%s": every page of the site would read as a search. ChatGPT's row stays alone, as Arc's (#828).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func sitesWhoseSearchesCantBeToldApartHaveNone() {
        #expect(SiteSearchHistory(Self.custom("https://github.com/%s")) == nil)
        #expect(SiteSearchHistory(Self.custom("https://docs.test/latest")) == nil)
        #expect(SiteSearchHistory(ChatGPTCommandBar.site) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func listsWhatIsTypedFirstThenTheNewest() throws {
        let github = try #require(SiteSearchHistory(Self.site("github.com")))
        func page(_ q: String, _ at: Double) -> (url: String, lastVisit: Date) { ("https://github.com/search?q=\(q)", Self.day(at)) }
        let pages = [page("swift+testing", 1), page("Swift+Testing", 5), page("swiftui+list", 3), page("async+swift", 9),
                     page("rust", 8), page("swi", 7), (url: "https://github.com/swift", lastVisit: Self.day(10))]
        #expect(github.past("swi", pages: pages, limit: 10) == ["Swift Testing", "swiftui list", "async swift"])
        #expect(github.past(" SWI ", pages: pages, limit: 2) == ["Swift Testing", "swiftui list"])
        #expect(github.past("test swi", pages: pages, limit: 10) == ["Swift Testing"])
        #expect(github.past("zig", pages: pages, limit: 10).isEmpty)
        #expect(github.past("", pages: pages, limit: 10).isEmpty)
        #expect(github.past("swi", pages: pages, limit: 0).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func offUnlessSwitchedOn() throws {
        #expect(!AppSettings().siteSearchHistory)
        #expect(try !JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).siteSearchHistory)
        var settings = AppSettings()
        settings.siteSearchHistory = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).siteSearchHistory)
        #expect(UsageStats.reportedSettings.contains("siteSearchHistory"))
    }
}
