import CraCore
import Foundation
import Testing

/// Arc's sites as rows of each profile's keywords, as Arc seeded them (#2563): the search engines page lists what Tab
/// offers, and removing or deactivating one there ends it.
struct SiteSearchSeedTests {
    static let youtube = SiteSearch.all.first { $0.host == "youtube.com" }!
    static let maps = SiteSearch.all.first { $0.host == "maps.google.com" }!
    /// Chromium's own row for YouTube, added as it was searched on and left inactive.
    static let chromiumYouTube = ChromiumSearchEngine(
        id: 16, name: "YouTube", keyword: "youtube.com", url: "https://www.youtube.com/results?search_query={searchTerms}&page={startPage?}&utm_source=opensearch",
        safeForAutoreplace: true, isActive: 0)

    /// The profile after seeding: one row per site, as `steps` adds them.
    static func seeded(without removed: Set<String> = []) -> [ChromiumSearchEngine] {
        SiteSearchSeed.steps(for: []).compactMap { step -> ChromiumSearchEngine? in
            guard case .add(let row) = step, !removed.contains(row.keyword) else { return nil }
            return row
        }
    }

    /// A profile with none of the sites gets every one, active and not Chromium's to replace, under its host.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func aProfileWithoutTheSitesGetsEveryOne() {
        let rows = Self.seeded()
        #expect(rows.count == SiteSearch.all.count)
        #expect(rows.allSatisfy { !$0.safeForAutoreplace && $0.isActive == 1 && $0.takesTab })
        let youtube = rows.first { $0.keyword == "youtube.com" }
        #expect(youtube?.name == "YouTube")
        #expect(youtube?.url == "https://www.youtube.com/results?search_query={searchTerms}")
        #expect(SiteSearchSeed.Step.add(youtube!).fields
                == ["step": "add", "keyword": "youtube.com", "name": "YouTube", "url": "https://www.youtube.com/results?search_query={searchTerms}"])
        #expect(SiteSearchSeed.Step.activate(keyword: "youtube.com").fields == ["step": "activate", "keyword": "youtube.com"])
    }

    /// A row already there stays as it is: one the user added under a keyword of their own, Chromium's row once edited or
    /// activated, and one deactivated, which stays off. Only Chromium's own inactive row is activated.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func rowsAlreadyThereKeepWhatTheUserMadeOfThem() {
        func youtubeSteps(_ row: ChromiumSearchEngine) -> [SiteSearchSeed.Step] {
            SiteSearchSeed.steps(for: [row], sites: [Self.youtube])
        }
        let added = ChromiumSearchEngine(id: 41, name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={searchTerms}")
        #expect(youtubeSteps(added).isEmpty, "added under the user's own keyword")
        var edited = Self.chromiumYouTube
        edited.keyword = "tube"
        edited.safeForAutoreplace = false
        #expect(youtubeSteps(edited).isEmpty, "Chromium's row given another keyword")
        var activated = Self.chromiumYouTube
        activated.isActive = 1
        #expect(youtubeSteps(activated).isEmpty)
        var deactivated = Self.chromiumYouTube
        deactivated.isActive = 2
        #expect(youtubeSteps(deactivated).isEmpty, "deactivated stays off")
        #expect(youtubeSteps(Self.chromiumYouTube) == [.activate(keyword: "youtube.com")])
        // Google's own search on www.google.com isn't Maps'.
        let google = ChromiumSearchEngine(name: "Google", keyword: "google.com", url: "https://www.google.com/search?q={searchTerms}")
        #expect(SiteSearchSeed.steps(for: [google], sites: [Self.maps]) == [.add(SiteSearchSeed.row(for: Self.maps))])
        // The starter pack's @history isn't a site.
        let history = ChromiumSearchEngine(name: "History", keyword: "youtube.com", url: "chrome://history/?q={searchTerms}",
                                           safeForAutoreplace: true, isActive: 1, starterPackID: 2)
        #expect(SiteSearchSeed.steps(for: [history], sites: [Self.youtube]) == [.add(SiteSearchSeed.row(for: Self.youtube))])
        // Another search of the user's on GitHub's page (its issues) isn't GitHub's row, so github.com still goes in and
        // "g" offers GitHub.
        let github = SiteSearch.all.first { $0.host == "github.com" }!
        let issues = ChromiumSearchEngine(name: "GitHub issues", keyword: "ghi", url: "https://github.com/search?q={searchTerms}&type=issues")
        #expect(SiteSearchSeed.steps(for: [issues], sites: [github]) == [.add(SiteSearchSeed.row(for: github))])
        // x.com and twitter.com search the same page: Chromium's x.com row is X's, and twitter.com still goes in, so
        // "twit" offers X.
        let x = SiteSearch.all.first { $0.host == "x.com" }!, twitter = SiteSearch.all.first { $0.host == "twitter.com" }!
        let chromiumX = ChromiumSearchEngine(name: "X", keyword: "x.com", url: "https://x.com/search?q={searchTerms}", safeForAutoreplace: true, isActive: 0)
        #expect(SiteSearchSeed.steps(for: [chromiumX], sites: [x, twitter]) == [.activate(keyword: "x.com"), .add(SiteSearchSeed.row(for: twitter))])
        var userX = chromiumX
        userX.safeForAutoreplace = false
        userX.isActive = 1
        #expect(SiteSearchSeed.steps(for: [userX], sites: [x, twitter]) == [.add(SiteSearchSeed.row(for: twitter))])
    }

    /// Once seeded, only the profile's rows decide, from the first letter as Arc's list did (#1244): "y" offers YouTube
    /// while its row is there and nothing once it was removed or deactivated, also after the next launch, which doesn't
    /// seed it again. Before seeding, Arc's list stands in.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func afterSeedingOnlyTheRowsDecide() throws {
        let rows = Self.seeded()
        let sites = SiteSearchSeed.sites(seeded: true, keywords: rows)
        let y = try #require(SiteSearch.match("y", completion: nil, keywords: rows, sites: sites))
        #expect(y.name == "YouTube" && y.color == "#FF0000" && y.hint == "Search YouTube")
        #expect(y.searchURL("c++") == Self.youtube.searchURL("c++"))
        #expect(SiteSearch.match("twit", completion: "twitch.tv", keywords: rows, sites: sites)?.host == "twitter.com")

        let removed = Self.seeded(without: ["youtube.com"])
        #expect(SiteSearch.match("y", completion: nil, keywords: removed, sites: SiteSearchSeed.sites(seeded: true, keywords: removed)) == nil)
        #expect(SiteSearch.match("youtube", completion: nil, keywords: removed, sites: SiteSearchSeed.sites(seeded: true, keywords: removed)) == nil)

        var deactivated = rows
        deactivated[deactivated.firstIndex(where: { $0.keyword == "youtube.com" })!].isActive = 2
        #expect(SiteSearch.match("y", completion: nil, keywords: deactivated, sites: SiteSearchSeed.sites(seeded: true, keywords: deactivated)) == nil)

        var renamed = rows
        renamed[renamed.firstIndex(where: { $0.keyword == "youtube.com" })!].keyword = "yt"
        let renamedSites = SiteSearchSeed.sites(seeded: true, keywords: renamed)
        #expect(SiteSearch.match("y", completion: nil, keywords: renamed, sites: renamedSites) == nil, "a keyword takes two letters")
        #expect(SiteSearch.match("yt", completion: nil, keywords: renamed, sites: renamedSites)?.color == "#FF0000")

        // A second profile that hasn't been seeded yet: Arc's list, whatever the first one removed.
        #expect(SiteSearch.match("y", completion: nil, keywords: [], sites: SiteSearchSeed.sites(seeded: false, keywords: []))?.name == "YouTube")
    }

    /// Each site as a row searches, colours and opens as Arc's list did: Google Maps too, whose search is on
    /// www.google.com, so an empty search opens Maps, not Google.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func aSeededSiteIsTheSiteItWas() {
        for site in SiteSearch.all {
            let row = SiteSearch(SiteSearchSeed.row(for: site))
            #expect(row.name == site.name && row.host == site.host && row.color == site.color, "\(site.host)")
            #expect(row.searchURL("a b&c") == site.searchURL("a b&c"), "\(site.host)")
            #expect(row.homeURL == site.homeURL, "\(site.host)")
        }
        let maps = SiteSearch(SiteSearchSeed.row(for: Self.maps))
        #expect(maps.color == "#FBBC05")
        #expect(maps.homeURL == "https://maps.google.com/")
    }

    /// The marker waits for the seed's write to land in Web Data: Chromium writes the table up to five seconds later, all
    /// its queued keyword changes at once, and a crash before that loses the rows, so the next launch seeds again. A step
    /// the user undid in those seconds (YouTube removed) doesn't hold the marker back.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func theMarkerWaitsForTheSeedToLand() {
        let youtube = SiteSearchSeed.row(for: Self.youtube), github = SiteSearchSeed.row(for: SiteSearch.all.first { $0.host == "github.com" }!)
        let x = ChromiumSearchEngine(name: "X", keyword: "x.com", url: "https://x.com/search?q={searchTerms}", safeForAutoreplace: true, isActive: 0)
        let steps: [SiteSearchSeed.Step] = [.add(youtube), .add(github), .activate(keyword: "x.com")]
        #expect(!SiteSearchSeed.landed(steps, in: [x]), "nothing written yet")
        var activated = x
        activated.isActive = 1
        #expect(SiteSearchSeed.landed(steps, in: [youtube, github, activated]))
        #expect(SiteSearchSeed.landed(steps, in: [github, activated]), "YouTube removed before the write")

        let activateOnly: [SiteSearchSeed.Step] = [.activate(keyword: "x.com")]
        #expect(!SiteSearchSeed.landed(activateOnly, in: [x]), "x.com still inactive on disk")
        #expect(SiteSearchSeed.landed(activateOnly, in: [activated]))
    }

    /// Chromium names a site it adds after the host it searched on, which for Spotify and Asana isn't the site's own:
    /// open.spotify.com is activated, and spotify.com goes in beside it, so "sp" still offers Spotify. A row of
    /// Chromium's whose address isn't one is nobody's site.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func chromiumsRowUnderAnotherHostKeepsTheSitesFirstLetter() throws {
        let spotify = SiteSearch.all.first { $0.host == "spotify.com" }!
        let open = ChromiumSearchEngine(name: "Spotify", keyword: "open.spotify.com", url: "https://open.spotify.com/search/{searchTerms}",
                                        safeForAutoreplace: true, isActive: 0)
        #expect(SiteSearchSeed.steps(for: [open], sites: [spotify]) == [.activate(keyword: "open.spotify.com"), .add(SiteSearchSeed.row(for: spotify))])
        var activated = open
        activated.isActive = 1
        activated.safeForAutoreplace = false
        let rows = [activated, SiteSearchSeed.row(for: spotify)]
        let sp = try #require(SiteSearch.match("sp", completion: nil, keywords: rows, sites: SiteSearchSeed.sites(seeded: true, keywords: rows)))
        #expect(sp.host == "spotify.com" && sp.color == "#1DB954")

        let broken = ChromiumSearchEngine(name: "Spotify", keyword: "spotify search", url: "not an address {searchTerms}",
                                          safeForAutoreplace: true, isActive: 0)
        #expect(SiteSearchSeed.steps(for: [broken], sites: [spotify]) == [.add(SiteSearchSeed.row(for: spotify))])
    }

    /// Settings ▸ Profiles ▸ Site shortcuts (Discussion #2190) still decides where a seeded site searches: Amazon on
    /// amazon.de, from the start of either host, typed in full and with Space, with its name and colour. A row the user
    /// sent to another site on the search engines page keeps that, and a removed one stays gone under both hosts.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2563"))
    func anAddressChangedInSettingsHoldsOnceSeeded() throws {
        let addresses = ["amazon.com": "https://www.amazon.de/s?k=%s"]
        func bar(_ rows: [ChromiumSearchEngine]) -> (keywords: [ChromiumSearchEngine], sites: [SiteSearch]) {
            let keywords = SiteSearchSeed.keywords(rows, addresses: addresses)
            return (keywords, SiteSearchSeed.sites(seeded: true, keywords: keywords, addresses: addresses))
        }
        let rows = Self.seeded(without: [])
        let (keywords, sites) = bar(rows)
        for typed in ["amazon", "amazon.com", "amazon.de"] {
            let site = try #require(SiteSearch.match(typed, completion: nil, keywords: keywords, sites: sites), "\(typed)")
            #expect(site.name == "Amazon" && site.color == "#FF9900", "\(typed)")
            #expect(site.searchURL("lamp") == "https://www.amazon.de/s?k=lamp", "\(typed)")
            #expect(site.homeURL == "https://www.amazon.de/", "\(typed)")
        }
        let full = try #require(SiteSearch.match("amazon.com", completion: nil, keywords: keywords, sites: sites))
        #expect(SiteSearch.acceptsSpace(for: "amazon.com", site: full, keywords: keywords, sites: sites, spaceTriggers: true))
        #expect(SiteSearch.spaceMatch(before: "amazon.com", after: "amazon.com ", typed: true, keywords: keywords, sites: sites, spaceTriggers: true) == full)
        #expect(sites.filter { $0.name != "Amazon" } == SiteSearchSeed.sites(seeded: true, keywords: rows).filter { $0.name != "Amazon" })

        var edited = rows
        edited[edited.firstIndex { $0.keyword == "amazon.com" }!].url = "https://shop.example/?q={searchTerms}"
        let own = bar(edited)
        #expect(SiteSearch.match("amazon", completion: nil, keywords: own.keywords, sites: own.sites)?.searchURL("lamp") == "https://shop.example/?q=lamp")
        #expect(SiteSearch.match("amazon.de", completion: nil, keywords: own.keywords, sites: own.sites) == nil)

        let removed = bar(Self.seeded(without: ["amazon.com"]))
        #expect(SiteSearch.match("amazon", completion: nil, keywords: removed.keywords, sites: removed.sites) == nil)
        #expect(SiteSearch.match("amazon.de", completion: nil, keywords: removed.keywords, sites: removed.sites) == nil)
    }
}
