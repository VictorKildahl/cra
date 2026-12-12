import CraCore
import Foundation
import Testing

/// Chromium or Safari's engine for any site (#1203): the Safari's Engine switch on every web page,
/// the command bar's way to it, and Settings' list of the sites with a chosen engine.
struct SiteEnginesTests {
    let sites = ProtectedMediaSites()
    let tab = UUID()
    let none = ProtectedMediaChoices()

    func row(_ url: String, _ engine: PageEngine, sites: ProtectedMediaSites? = nil) -> SafariEngineRow? {
        ProtectedVideoPages().row(tab: tab, url: url, engine: engine, sites: sites ?? self.sites, choices: none)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1203")) func everyWebPageHasTheSwitch() {
        // A page that never asked for Widevine gets it too, http or https.
        #expect(row("https://github.com/VictorKildahl/cra", .chromium) == .off)
        #expect(row("http://127.0.0.1:8123/page.html", .chromium) == .off)
        #expect(row("https://github.com/", .webKit) == .on)
        // Not where no website is, and not with protected media in WebKit turned off (every page Chromium's).
        for url in ["chrome://settings", "about:blank", "file:///Users/a/b.html", "cra://debug", ""] {
            #expect(row(url, .chromium) == nil, "\(url)")
        }
        #expect(row("https://github.com/", .chromium, sites: ProtectedMediaSites(isEnabled: false)) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1540")) func aMixedSitesPagesHaveTheSwitchToo() {
        // YouTube's ordinary pages never ask for Widevine, so they had no row and YouTube had no way into
        // Safari's engine (#1540, Discord). Now: the whole-site switch, and the command bar's way to it.
        for url in ["https://www.youtube.com/", "https://www.youtube.com/watch?v=cat", "https://athome.fandango.com/"] {
            #expect(row(url, .chromium) == .off, "\(url)")
        }
        #expect(SafariEngineCommand.title(row: row("https://www.youtube.com/watch?v=cat", .chromium), engine: .chromium)
            == "Open in Safari’s Engine")
        // Its click moves the whole site, every video, and the page there says On; Chromium again makes it mixed again.
        let watch = "https://www.youtube.com/watch?v=cat"
        var choices = none.choosing(.webKit, for: watch)
        var sites = ProtectedMediaSites(choices: choices)
        #expect(sites.engine(for: "https://www.youtube.com/watch?v=dog") == .webKit && sites.mixedSite(for: watch) == nil)
        #expect(ProtectedVideoPages().row(tab: tab, url: watch, engine: .webKit, sites: sites, choices: choices) == .on)
        choices = choices.choosing(.chromium, for: watch)
        sites = ProtectedMediaSites(choices: choices)
        #expect(sites.engine(for: watch) == .chromium && sites.mixedSite(for: watch)?.host == "youtube.com")
        #expect(ProtectedVideoPages().row(tab: tab, url: watch, engine: .chromium, sites: sites, choices: choices) == .off)
        // A page that asked for Widevine keeps the videos' row; Always keeps its own.
        var pages = ProtectedVideoPages()
        _ = pages.widevineRequested(tab: tab, url: watch, sites: self.sites, choices: none)
        #expect(pages.row(tab: tab, url: watch, engine: .chromium, sites: self.sites, choices: none) == .videosOff)
        let always = none.switchingProtectedVideos(true, on: try! #require(self.sites.mixedSite(for: watch)))
        #expect(ProtectedVideoPages().row(tab: tab, url: watch, engine: .chromium, sites: self.sites, choices: always) == .protectedVideos)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1203")) func anySiteMovesToSafarisEngineAndBack() {
        let github = "https://github.com/VictorKildahl/cra/issues"
        var choices = none.choosing(.webKit, for: github)
        #expect(choices.added == ["github.com"])
        var sites = ProtectedMediaSites(extraHosts: choices.added, removedHosts: choices.removed)
        #expect(sites.engine(for: "https://github.com/") == .webKit)
        #expect(sites.engine(for: "https://gist.github.com/") == .webKit)
        #expect(sites.engine(for: "https://gitlab.com/") == .chromium)
        // A Chromium page's own link to it moves before its request goes out, as a service's does.
        #expect(sites.handoff(from: .chromium, to: "https://github.com/x", method: "GET") == .webKit)
        // Back, and kept there: Widevine failing doesn't move it again.
        choices = choices.choosing(.chromium, for: github)
        sites = ProtectedMediaSites(extraHosts: choices.added, removedHosts: choices.removed)
        #expect(choices.added.isEmpty && sites.engine(for: "https://github.com/") == .chromium)
        #expect(!sites.movesWhenWidevineFails(at: github, choices: choices, incognito: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1203")) func theServicesListStillWins() {
        // A site chosen for Safari's engine and then forgotten leaves the services alone.
        var choices = none.choosing(.webKit, for: "https://github.com/").forgetting("github.com")
        #expect(choices == none)
        var sites = ProtectedMediaSites(extraHosts: choices.added, removedHosts: choices.removed)
        #expect(sites.engine(for: "https://open.spotify.com/") == .webKit && sites.engine(for: "https://github.com/") == .chromium)
        // Netflix taken back to Chromium, then that choice removed in Settings: Safari's engine again, by itself.
        choices = none.choosing(.chromium, for: "https://www.netflix.com/browse")
        #expect(ProtectedMediaSites(extraHosts: choices.added, removedHosts: choices.removed).engine(for: "https://www.netflix.com/") == .chromium)
        choices = choices.forgetting("netflix.com")
        sites = ProtectedMediaSites(extraHosts: choices.added, removedHosts: choices.removed)
        #expect(sites.engine(for: "https://www.netflix.com/") == .webKit)
        #expect(choices.removed.isEmpty && choices.kept.isEmpty, "www.netflix.com, kept under netflix.com, goes with it")
        // Forgetting a site under a listed entry doesn't take the entry off.
        choices = none.forgetting("www.netflix.com")
        #expect(ProtectedMediaSites(removedHosts: choices.removed).engine(for: "https://www.netflix.com/") == .webKit)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1203")) func settingsListsTheChosenSites() {
        var choices = none.choosing(.webKit, for: "https://www.github.com/")
            .choosing(.chromium, for: "https://www.netflix.com/browse")
            .choosing(.chromium, for: "https://www.amazon.com/gp/video/detail/1")
            .choosing(.chromium, for: "https://news.example.org/")
        #expect(choices.siteEngines == [
            SiteEngineChoice(site: "amazon.com/gp/video", engine: .chromium),
            SiteEngineChoice(site: "netflix.com", engine: .chromium),
            SiteEngineChoice(site: "news.example.org", engine: .chromium),
            SiteEngineChoice(site: "www.github.com", engine: .webKit),
        ], "www.netflix.com and www.amazon.com, kept under the entries they fall under, aren't rows of their own")
        // Removing a row removes that choice only.
        choices = choices.forgetting("amazon.com/gp/video")
        #expect(choices.siteEngines.map(\.site) == ["netflix.com", "news.example.org", "www.github.com"])
        #expect(ProtectedMediaSites(removedHosts: choices.removed).engine(for: "https://www.amazon.com/gp/video") == .webKit)
        choices = choices.forgetting("www.github.com").forgetting("news.example.org").forgetting("netflix.com")
        #expect(choices.siteEngines.isEmpty)
        // Its toasts and the mixed sites' Always aren't engine choices: removing rows keeps them.
        let told = ProtectedMediaChoices(told: ["Spotify"], protectedVideos: ["youtube.com"]).choosing(.webKit, for: "https://a.com/")
        #expect(told.forgetting("a.com") == ProtectedMediaChoices(told: ["Spotify"], protectedVideos: ["youtube.com"]))
        #expect(told.siteEngines == [SiteEngineChoice(site: "a.com", engine: .webKit)])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1203")) func theCommandIsTheSwitch() {
        #expect(SafariEngineCommand.title(row: .off, engine: .chromium) == "Open in Safari’s Engine")
        #expect(SafariEngineCommand.title(row: .videosOff, engine: .chromium) == "Open in Safari’s Engine")
        #expect(SafariEngineCommand.title(row: .on, engine: .webKit) == "Open in Chromium")
        #expect(SafariEngineCommand.title(row: .thisVideo, engine: .webKit) == "Open in Chromium")
        #expect(SafariEngineCommand.title(row: .protectedVideos, engine: .webKit) == "Open in Chromium")
        // Nothing to do: no row, or a Chromium page of a site whose videos already switch by themselves.
        #expect(SafariEngineCommand.title(row: nil, engine: .chromium) == nil)
        #expect(SafariEngineCommand.title(row: .protectedVideos, engine: .chromium) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1203")) func theSwitchSaysWhatDoesntCarryOver() {
        let on = SafariEngineRow.off.help(site: "github.com")
        #expect(on.hasPrefix("github.com opens in Safari’s engine"))
        for said in ["extensions", "Boost", "cookies", "signed in", "Google"] { #expect(on.contains(said), "\(said)") }
        #expect(SafariEngineRow.on.help(site: "github.com").contains("Chromium again"))
        for row in [SafariEngineRow.on, .off, .videosOff, .protectedVideos, .thisVideo] { #expect(!row.help(site: "a.com").isEmpty) }
    }
}
