import CraCore
import Foundation
import Testing

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (GitHub Discussion #751, not in Arc): Chromium's force dark, on only
/// while the switch is on and websites are dark, as Blink would darken light pages in a light browser too.
struct DarkWebsitesTests {
    /// #1831: with Dark websites off, Cra wrote false into the force-dark pref, over Chromium's default, which is what
    /// chrome://flags' "Auto Dark Mode for Web Contents" turns on, so the flag stopped darkening pages. Off now puts
    /// the pref back to that default; on still sets it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1831"))
    func offLeavesChromiumsDefaultSoTheFlagStillDarkens() {
        #expect(DarkWebsites.prefChange(false) == .reset)
        #expect(DarkWebsites.prefChange(true) == .set("true"))
    }

    @Test func darkensOnlyWhileWebsitesAreDark() {
        #expect(DarkWebsites.pref == "webkit.webprefs.force_dark_mode_enabled")
        // Automatic follows the Mac.
        #expect(DarkWebsites.darkens(enabled: true, appearance: .automatic, macDark: true))
        #expect(!DarkWebsites.darkens(enabled: true, appearance: .automatic, macDark: false))
        // View ▸ Appearance's Dark and Light decide whatever the Mac shows.
        #expect(DarkWebsites.darkens(enabled: true, appearance: .dark, macDark: false))
        #expect(!DarkWebsites.darkens(enabled: true, appearance: .light, macDark: true))
        // Off, never.
        for appearance in WebsiteAppearance.allCases {
            for macDark in [true, false] {
                #expect(!DarkWebsites.darkens(enabled: false, appearance: appearance, macDark: macDark))
            }
        }
        #expect(DarkWebsites.json(true) == "true" && DarkWebsites.json(false) == "false")
    }

    @Test func offByDefaultAndKeptInSettings() throws {
        #expect(!AppSettings().darkenWebsites)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.darkenWebsites, "a settings.json from before the switch keeps pages as they were")
        var settings = AppSettings()
        settings.darkenWebsites = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.darkenWebsites)
    }

    /// What a page in Safari's engine is told (#1449): the websites' Light or Dark, as Chromium's pages see it, never
    /// the space's colour. Automatic follows the Mac both ways.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1449"))
    func pagesSeeTheWebsitesAppearance() {
        #expect(WebsiteAppearance.automatic.pagesDark(macDark: true))
        #expect(!WebsiteAppearance.automatic.pagesDark(macDark: false))
        #expect(WebsiteAppearance.dark.pagesDark(macDark: false))
        #expect(!WebsiteAppearance.light.pagesDark(macDark: true))
        // Dark websites darkens exactly while pages see Dark.
        for appearance in WebsiteAppearance.allCases {
            for macDark in [true, false] {
                #expect(DarkWebsites.darkens(enabled: true, appearance: appearance, macDark: macDark)
                        == appearance.pagesDark(macDark: macDark))
            }
        }
    }

    @Test func adaptiveDarkSiteHostNormalization() {
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://Docs.Example.com/a?b#c") == "docs.example.com")
        #expect(AdaptiveDarkPolicy.siteHost(of: "http://user:pw@example.com:8080/") == "example.com")
        #expect(AdaptiveDarkPolicy.siteHost(of: "http://[::1]:3000/") == "[::1]")
        #expect(AdaptiveDarkPolicy.siteHost(of: "file:///tmp/a.html") == nil)
        #expect(AdaptiveDarkPolicy.siteHost(of: "cra://settings") == nil)
        #expect(AdaptiveDarkPolicy.siteHost(of: "chrome-extension://abc/popup.html") == nil)
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://") == nil)
        let tooLong = "https://" + String(repeating: "a", count: 260) + ".com/"
        #expect(AdaptiveDarkPolicy.siteHost(of: tooLong) == nil)
    }

    @Test func adaptiveDarkPlanRequiresDarkModeAndHonorsOverrides() {
        var settings = AppSettings()
        settings.websiteAppearance = .dark
        #expect(!settings.adaptiveDarkPlan(macDark: false).adapts(url: "https://example.com/"))

        // Global ON: web and file pages adapt; browser internal schemes do not.
        settings.darkenWebsites = true
        let darkPlan = settings.adaptiveDarkPlan(macDark: false)
        #expect(darkPlan.adapts(url: "https://example.com/"))
        #expect(darkPlan.adapts(url: "file:///tmp/page.html"))
        #expect(!darkPlan.adapts(url: "cra://settings"))
        #expect(!darkPlan.adapts(url: "chrome-extension://abc/popup.html"))
        // Light mode turns everything off even when global is on.
        settings.websiteAppearance = .light
        #expect(!settings.adaptiveDarkPlan(macDark: true).adapts(url: "https://example.com/"))

        // Per-site opt-out via lightWebsites (with subdomains) beats global ON.
        settings.websiteAppearance = .dark
        settings.lightWebsites = [KeepActiveSite(host: "news.example", includesSubdomains: true)]
        let optedOut = settings.adaptiveDarkPlan(macDark: false)
        #expect(!optedOut.adapts(url: "https://news.example/article"))
        #expect(!optedOut.adapts(url: "https://sub.news.example/article"))
        #expect(optedOut.adapts(url: "https://other.example/"))

        // Per-site opt-in via adaptiveDarkSites beats global OFF.
        settings.darkenWebsites = false
        settings.lightWebsites = nil
        settings.adaptiveDarkSites = ["docs.example": true]
        let optedIn = settings.adaptiveDarkPlan(macDark: false)
        #expect(optedIn.adapts(url: "https://docs.example/guide"))
        #expect(!optedIn.adapts(url: "https://other.example/"))
    }

    /// The row flips what it shows (#1529): a subdomain opted in under a site kept light goes light by losing its own
    /// opt-in, and the site kept light stays so; a site turned off on its own goes dark by losing that, not by joining
    /// the light list.
    @Test func theRowFlipsWhatItShowsUnderAnotherSitesChoice() {
        var settings = AppSettings()
        settings.darkenWebsites = true
        settings.lightWebsites = [KeepActiveSite(host: "example.com", includesSubdomains: true)]
        settings.adaptiveDarkSites = ["docs.example.com": true]
        #expect(settings.darkensSite(url: "https://docs.example.com/a"))
        settings.toggleAdaptiveDarkWebsite(url: "https://docs.example.com/a")
        #expect(!settings.darkensSite(url: "https://docs.example.com/a"), "the row's Off: the subdomain light again")
        #expect(!settings.darkensSite(url: "https://example.com/"), "the site kept light stays light")
        #expect(settings.lightWebsites?.map(\.host) == ["example.com"], "the light list as it was")

        var off = AppSettings()
        off.darkenWebsites = true
        off.adaptiveDarkSites = ["news.example": false]
        #expect(!off.darkensSite(url: "https://news.example/"))
        off.toggleAdaptiveDarkWebsite(url: "https://news.example/")
        #expect(off.darkensSite(url: "https://news.example/"), "the row's On: the site dark again")
        #expect(off.lightWebsites == nil, "and not kept light")
    }

    @Test func togglingSiteWhenGlobalIsOffOptsInAndForgetsOnSecondToggle() {
        var settings = AppSettings()
        settings.darkenWebsites = false
        #expect(settings.darkWebsiteSiteChoice(url: "https://docs.example/") == .default)
        #expect(!settings.darkensSite(url: "https://docs.example/"))

        settings.toggleAdaptiveDarkWebsite(url: "https://docs.example/page")
        #expect(settings.adaptiveDarkSites == ["docs.example": true])
        #expect(settings.darkWebsiteSiteChoice(url: "https://docs.example/") == .on)
        #expect(settings.darkensSite(url: "https://docs.example/"))

        // Toggling again returns to default and clears the map to nil.
        settings.toggleAdaptiveDarkWebsite(url: "https://docs.example/other")
        #expect(settings.adaptiveDarkSites == nil)
        #expect(settings.darkWebsiteSiteChoice(url: "https://docs.example/") == .default)
        #expect(!settings.darkensSite(url: "https://docs.example/"))

        // Non-http(s) URLs are ignored.
        settings.toggleAdaptiveDarkWebsite(url: "cra://settings")
        #expect(settings.adaptiveDarkSites == nil)
    }

    @Test func adaptiveDarkSitesNormalizedCappedAndNeverReported() throws {
        var raw: [String: Bool] = [
            "bad host/": true,
            "UPPER.EXAMPLE": false,
            "upper.example": true,
        ]
        for i in 1..<AdaptiveDarkPolicy.maxSites {
            raw["s\(i).example"] = true
        }
        raw["zzzz-overflow.example"] = false
        let json = try JSONEncoder().encode(["adaptiveDarkSites": raw])
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        let sites = try #require(decoded.adaptiveDarkSites)
        #expect(sites.count == AdaptiveDarkPolicy.maxSites)
        #expect(sites["bad host/"] == nil)
        #expect(sites["UPPER.EXAMPLE"] == nil)
        #expect(sites["upper.example"] == true)
        #expect(sites["zzzz-overflow.example"] == nil)

        // Default AppSettings omits adaptiveDarkSites completely from JSON.
        let plain = try JSONEncoder().encode(AppSettings())
        #expect(!String(decoding: plain, as: UTF8.self).contains("adaptiveDarkSites"))
        #expect(!UsageStats.reportedSettings.contains("adaptiveDarkSites"))
    }
}
