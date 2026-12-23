import CraCore
import Foundation
import Testing

/// Past searches round the typed row of a site search (#2478), as in Arc, on unless switched off.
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

    /// Arc 1.167.1, from two recordings: `s` with `swi` searched before completes to `swi`, which is the first row, and the
    /// typed `s` is under it. With `swift` searched as well, both are above the typed row (`sw`: swift, swi, sw).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func theNewestPastSearchThatBeginsWithWhatIsTypedCompletesItAndComesFirst() throws {
        let github = try #require(SiteSearchHistory(Self.site("github.com")))
        func page(_ q: String, _ at: Double) -> (url: String, lastVisit: Date) { ("https://github.com/search?q=\(q)", Self.day(at)) }
        func rows(_ typed: String, completing: Bool = true, _ pages: [(url: String, lastVisit: Date)], limit: Int = 10) -> SiteSearchHistory.Rows {
            github.rows(typed: typed, completing: completing, pages: pages, limit: limit)
        }
        #expect(rows("s", [page("swi", 1)]) == .init(above: ["swi"], below: []))
        #expect(rows("sw", [page("swi", 1), page("swift", 2)]) == .init(above: ["swift", "swi"], below: []))
        let pages = [page("swift+testing", 1), page("Swiftui+list", 3), page("async+swift", 9)]
        #expect(rows("swi", pages) == .init(above: ["Swiftui list", "swift testing"], below: ["async swift"]))
        #expect(rows("swi", pages, limit: 2) == .init(above: ["Swiftui list", "swift testing"], below: []))
        // Only words further in begin with it: there is nothing to write after what is typed.
        #expect(rows("test", pages) == .init(above: [], below: ["swift testing"]))
        // Delete took the completion away, or the caret is inside the text: what is typed is searched.
        #expect(rows("swi", completing: false, pages) == .init(above: [], below: ["Swiftui list", "swift testing", "async swift"]))
        #expect(rows("zig", pages) == .init(above: [], below: []))
        #expect(rows("", pages) == .init(above: [], below: []))
    }

    /// The field writes the rest after exactly what is in it, so a past search it can't be written after isn't first:
    /// Return would search something the field doesn't show.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func completesOnlyWhatTheFieldCanShow() throws {
        let github = try #require(SiteSearchHistory(Self.site("github.com")))
        let pages = [(url: "https://github.com/search?q=caf%C3%A9+menu", lastVisit: Self.day(1))]
        #expect(github.rows(typed: "Caf\u{e9} ", completing: true, pages: pages, limit: 5).above == ["caf\u{e9} menu"])
        #expect(github.rows(typed: "cafe", completing: true, pages: pages, limit: 5) == .init(above: [], below: ["caf\u{e9} menu"]))
        #expect(github.rows(typed: "caf\u{e9}  ", completing: true, pages: pages, limit: 5) == .init(above: [], below: ["caf\u{e9} menu"]))
    }

    /// "swift" was searched itself: Return searches it again, not the longer search made since. Arc's recording: `swi` with
    /// `swi` and the newer `swift` searched before keeps `swi` first and completes nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func whatWasSearchedAsTypedStaysFirst() throws {
        let github = try #require(SiteSearchHistory(Self.site("github.com")))
        let pages = [(url: "https://github.com/search?q=Swift", lastVisit: Self.day(1)), (url: "https://github.com/search?q=swift+testing", lastVisit: Self.day(2))]
        #expect(github.rows(typed: "swift", completing: true, pages: pages, limit: 5) == .init(above: [], below: ["swift testing"]))
        #expect(github.rows(typed: "swif", completing: true, pages: pages, limit: 5) == .init(above: ["swift testing", "Swift"], below: []))
    }

    /// On by default, as in Arc. Cra 1.0.4 had it off and saved that for everyone, so settings without the mark turn it on once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2478"))
    func onUnlessSwitchedOff() throws {
        func load(_ json: String) throws -> AppSettings { try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)) }
        #expect(AppSettings().siteSearchHistory && AppSettings().siteSearchHistoryDefaultMigrated)
        #expect(try load("{}").siteSearchHistory)
        #expect(try load(#"{"siteSearchHistory": false}"#).siteSearchHistory)
        #expect(try !load(#"{"siteSearchHistory": false, "siteSearchHistoryDefaultMigrated": true}"#).siteSearchHistory)
        var settings = try load(#"{"siteSearchHistory": false}"#)
        settings.siteSearchHistory = false
        #expect(try !JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).siteSearchHistory)
        var unmarked = AppSettings()
        unmarked.siteSearchHistoryDefaultMigrated = false
        #expect(AppSettings().applyingSynced(unmarked).siteSearchHistoryDefaultMigrated)
        #expect(UsageStats.reportedSettings.contains("siteSearchHistory"))
        #expect(UsageStats.unreportedSettings.contains("siteSearchHistoryDefaultMigrated"))
    }
}
