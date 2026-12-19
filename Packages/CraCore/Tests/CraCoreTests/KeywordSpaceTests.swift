import CraCore
import Foundation
import Testing

/// Space after a search engine's keyword scopes the command bar to it, as Chromium's omnibox (GitHub #944).
struct KeywordSpaceTests {
    static let youtube = ChromiumSearchEngine(name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={searchTerms}")
    static let duck = ChromiumSearchEngine(name: "DuckDuckGo", keyword: "duckduckgo.com", url: "https://duckduckgo.com/?q={searchTerms}",
                                           prepopulateID: 92, safeForAutoreplace: true, isActive: 0)
    /// A site Chromium added by itself while browsing: inactive, Tab skips it, so does Space.
    static let visited = ChromiumSearchEngine(name: "example.com", keyword: "example.com", url: "https://example.com/?s={searchTerms}",
                                              safeForAutoreplace: true, isActive: 0)
    static let keywords = [youtube, duck, visited]

    private func match(_ before: String, _ after: String, typed: Bool = true, spaceTriggers: Bool = true) -> String? {
        SiteSearch.spaceMatch(before: before, after: after, typed: typed, keywords: Self.keywords, spaceTriggers: spaceTriggers)?.name
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func spaceAfterAKeywordTypedInFullScopesTheBar() {
        #expect(match("yt", "yt ") == "YouTube")
        #expect(match("YT", "YT ") == "YouTube")
        #expect(match("duckduckgo.com", "duckduckgo.com ") == "DuckDuckGo")
        #expect(match("www.duckduckgo.com", "www.duckduckgo.com ") == "DuckDuckGo")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func spaceDoesNothingElse() {
        // A keyword only started, an inactive one, a space not at the end, a pasted one, or Tab-only picked.
        #expect(match("y", "y ") == nil)
        #expect(match("example.com", "example.com ") == nil)
        #expect(match("yt", " yt") == nil)
        #expect(match("yt", "yt ", typed: false) == nil)
        #expect(match("yt", "yt ", spaceTriggers: false) == nil)
        // Backspace out of the scope gives back "yt " (Chromium's ClearKeyword): the next Space types one.
        #expect(match("yt ", "yt  ") == nil)
        #expect(match("", " ") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func theSettingIsOnUntilTabAloneIsPicked() {
        #expect(SiteSearch.spaceTriggersPref == "omnibox.keyword_space_triggering_enabled")
        #expect(SiteSearch.spaceTriggers(prefJSON: nil))
        #expect(SiteSearch.spaceTriggers(prefJSON: "true"))
        #expect(!SiteSearch.spaceTriggers(prefJSON: "false"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func aProfileWithoutAChoiceTakesArcsTabOnly() {
        let none = Data(#"{"omnibox":{"prevent_url_elisions":false},"profile":{"name":"Default"}}"#.utf8)
        let chose = Data(#"{"omnibox":{"keyword_space_triggering_enabled":true}}"#.utf8)
        let choseTab = Data(#"{"omnibox":{"keyword_space_triggering_enabled":false}}"#.utf8)
        #expect(SiteSearch.takesArcSpaceDefault(livePrefJSON: "true", preferencesFile: none))
        #expect(SiteSearch.takesArcSpaceDefault(livePrefJSON: "true", preferencesFile: Data("{}".utf8)))
        #expect(!SiteSearch.takesArcSpaceDefault(livePrefJSON: "true", preferencesFile: chose))
        #expect(!SiteSearch.takesArcSpaceDefault(livePrefJSON: "false", preferencesFile: choseTab))
        // Not loaded yet, no file, or one that isn't JSON: left alone.
        #expect(!SiteSearch.takesArcSpaceDefault(livePrefJSON: nil, preferencesFile: none))
        #expect(!SiteSearch.takesArcSpaceDefault(livePrefJSON: "true", preferencesFile: nil))
        #expect(!SiteSearch.takesArcSpaceDefault(livePrefJSON: "true", preferencesFile: Data("{".utf8)))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2048"))
    func acceptsSpaceMatchesOnlyExactUsableKeywordsWhenEnabled() {
        let ytSite = SiteSearch(Self.youtube)
        let duckSite = SiteSearch(Self.duck)
        let githubBuiltIn = SiteSearch.all.first { $0.host == "github.com" }!
        let urlShortcut = ChromiumSearchEngine(name: "Cra Repo", keyword: "ghcra", url: "https://github.com/VictorKildahl/cra")
        let allKeywords = Self.keywords + [urlShortcut]

        // Exact usable keyword with Space-or-Tab enabled: Space is accepted.
        #expect(SiteSearch.acceptsSpace(for: "yt", site: ytSite, keywords: allKeywords, spaceTriggers: true))
        #expect(SiteSearch.acceptsSpace(for: "YT", site: ytSite, keywords: allKeywords, spaceTriggers: true))
        #expect(SiteSearch.acceptsSpace(for: "duckduckgo.com", site: duckSite, keywords: allKeywords, spaceTriggers: true))
        #expect(SiteSearch.acceptsSpace(for: "www.duckduckgo.com", site: duckSite, keywords: allKeywords, spaceTriggers: true))

        // Tab-only setting: Space is never advertised even on an exact keyword.
        #expect(!SiteSearch.acceptsSpace(for: "yt", site: ytSite, keywords: allKeywords, spaceTriggers: false))
        #expect(!SiteSearch.acceptsSpace(for: "duckduckgo.com", site: duckSite, keywords: allKeywords, spaceTriggers: false))

        // Partial prefix, trailing or leading spaces (e.g. post-Backspace "yt "), built-in-only site not in keywords,
        // inactive auto-added keyword, URL shortcut without {searchTerms}, or mismatched site: Tab alone.
        #expect(!SiteSearch.acceptsSpace(for: "y", site: ytSite, keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: "duck", site: duckSite, keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: "yt ", site: ytSite, keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: " yt", site: ytSite, keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: "github.com", site: githubBuiltIn, keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: "example.com", site: SiteSearch(Self.visited), keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: "ghcra", site: SiteSearch(urlShortcut), keywords: allKeywords, spaceTriggers: true))
        #expect(!SiteSearch.acceptsSpace(for: "yt", site: duckSite, keywords: allKeywords, spaceTriggers: true))
    }
}
