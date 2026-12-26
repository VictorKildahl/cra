import CraCore
import Foundation
import Testing

/// Settings ▸ General ▸ Pages ▸ "Dark websites" (GitHub Discussion #751, not in Arc): Chromium's force dark, on only
/// while the switch is on and websites are dark, as Blink would darken light pages in a light browser too.
struct DarkWebsitesTests {
    /// #1831: with Dark websites off, Cra wrote false into the force-dark pref, over Chromium's default, which is what
    /// chrome://flags' "Auto Dark Mode for Web Contents" turns on, so the flag stopped darkening pages. Off now puts
    /// the pref back to that default; on still sets it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1831"))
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
    @Test(.bug("https://github.com/crabrowser/cra/issues/1449"))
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

    @Test func adaptiveDarkSiteHostMatchesChromiumCanonicalHost() {
        // Punycode and Unicode IDNs both canonicalize to ASCII Punycode, matching Chromium's GURL::host().
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://xn--bcher-kva.example/") == "xn--bcher-kva.example")
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://bücher.example/") == "xn--bcher-kva.example")
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://BÜCHER.EXAMPLE/path") == "xn--bcher-kva.example")
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://www.bücher.example/") == "www.xn--bcher-kva.example")
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://xn--bcher-kva.example./") == "xn--bcher-kva.example.")
        // Percent-encoded host characters decode as GURL does; forbidden decoded chars are rejected.
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://example%2ecom/") == "example.com")
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://%78%6e--bcher-kva.example/") == "xn--bcher-kva.example")
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://foo%20bar.example/") == nil)
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://foo%2fbar.example/") == nil)
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://foo%7fbar.example/") == nil)
        // IPv6 literals stay bracketed and lowercased.
        #expect(AdaptiveDarkPolicy.siteHost(of: "http://[::1]:3000/") == "[::1]")
        #expect(AdaptiveDarkPolicy.siteHost(of: "http://[2001:DB8::1]:8080/a") == "[2001:db8::1]")
        // Trailing dot is preserved to match Chromium's GURL::host().
        #expect(AdaptiveDarkPolicy.siteHost(of: "https://example.com./") == "example.com.")

        // Plan.adapts matches Punycode and Unicode IDN URLs consistently.
        var settings = AppSettings()
        settings.websiteAppearance = .dark
        settings.darkenWebsites = true
        settings.lightWebsites = [KeepActiveSite(host: "xn--bcher-kva.example", includesSubdomains: true)]
        let plan = settings.adaptiveDarkPlan(macDark: false)
        #expect(!plan.adapts(url: "https://xn--bcher-kva.example/"))
        #expect(!plan.adapts(url: "https://bücher.example/"))
        #expect(!plan.adapts(url: "https://sub.bücher.example/"))
        #expect(plan.adapts(url: "https://other.example/"))

        // normalizedSites canonicalizes Unicode IDN keys and prefers already-canonical keys.
        let normalized = AdaptiveDarkPolicy.normalizedSites([
            "BÜCHER.EXAMPLE": false,
            "xn--bcher-kva.example": true,
            "bad/host": true,
            "bücher/path": true,
        ])
        #expect(normalized == ["xn--bcher-kva.example": true])
        #expect(AdaptiveDarkPolicy.normalizedSites(["bücher.example": true]) == ["xn--bcher-kva.example": true])
        #expect(AdaptiveDarkPolicy.normalizedSites(["bücher.example:8080": true]) == nil)
    }

    @Test func toggleDarkWebsiteRoundTripsIPv6IDNAndTrailingDotHosts() {
        // IPv6 loopback toggles cleanly without appending dead unbracketed `::1` entries.
        var ipv6 = AppSettings()
        ipv6.darkenWebsites = true
        ipv6.toggleDarkWebsite(url: "http://[::1]:3000/")
        #expect(ipv6.lightWebsites?.map(\.host) == ["[::1]"])
        #expect(ipv6.keepsLight(url: "http://[::1]:3000/"))
        #expect(!ipv6.adaptiveDarkPlan(macDark: true).adapts(url: "http://[::1]:3000/"))
        ipv6.toggleDarkWebsite(url: "http://[::1]:3000/other")
        #expect(ipv6.lightWebsites == nil)

        // Repeated toggles never accumulate duplicate entries.
        for _ in 0..<3 {
            ipv6.toggleDarkWebsite(url: "http://[::1]:3000/")
            ipv6.toggleDarkWebsite(url: "http://[::1]:3000/")
        }
        #expect(ipv6.lightWebsites == nil)

        // www. stripping handles trailing dot and avoids producing an empty host for `https://www./`.
        var trailing = AppSettings()
        trailing.darkenWebsites = true
        trailing.toggleDarkWebsite(url: "https://www.example.com./")
        #expect(trailing.lightWebsites?.map(\.host) == ["example.com"])
        trailing.toggleDarkWebsite(url: "https://www./")
        #expect(trailing.lightWebsites?.map(\.host) == ["example.com", "www"])
        trailing.toggleDarkWebsite(url: "https://./")
        #expect(trailing.lightWebsites?.map(\.host) == ["example.com", "www"])

        // IDN with www. strips www. and stores canonical Punycode.
        var idn = AppSettings()
        idn.darkenWebsites = true
        idn.toggleDarkWebsite(url: "https://www.bücher.example/book")
        #expect(idn.lightWebsites?.map(\.host) == ["xn--bcher-kva.example"])
        #expect(idn.keepsLight(url: "https://xn--bcher-kva.example/"))
        idn.toggleDarkWebsite(url: "https://xn--bcher-kva.example/")
        #expect(idn.lightWebsites == nil)
    }

    @Test func keepActiveSitePreservesIPv6BracketsAndCanonicalizesIDN() {
        #expect(KeepActiveSite.parse("[::1]")?.host == "[::1]")
        #expect(KeepActiveSite.parse("http://[::1]:3000/")?.host == "[::1]")
        #expect(KeepActiveSite.parse("http://[2001:DB8::1]:8080/a")?.host == "[2001:db8::1]")
        #expect(KeepActiveSite.parse("[*.][::1]")?.host == "[::1]")
        #expect(KeepActiveSite.parse("[*.][::1]")?.includesSubdomains == true)

        // Round-trip parsing and tidying preserve IPv6 and deduplicate variants.
        let parsed = KeepActiveSite.parse("http://[::1]:3000/")
        #expect(parsed.flatMap { KeepActiveSite.parse($0.host) }?.host == "[::1]")
        let tidied = KeepActiveSite.tidied([
            KeepActiveSite(host: "http://[::1]:3000/"),
            KeepActiveSite(host: "[::1]"),
            KeepActiveSite(host: "bücher.example"),
            KeepActiveSite(host: "xn--bcher-kva.example"),
        ])
        #expect(tidied.map(\.host) == ["[::1]", "xn--bcher-kva.example"])

        // Matching works with bracketed, unbracketed, uppercase IPv6, and Unicode/Punycode IDN hosts.
        let v6 = KeepActiveSite(host: "[::1]", includesSubdomains: false)
        #expect(v6.matches(host: "[::1]"))
        #expect(v6.matches(host: "::1"))
        #expect(v6.matches(url: "http://[::1]:3000/"))
        #expect(v6.chromePattern == "[::1]")
        let v6Full = KeepActiveSite(host: "http://[2001:DB8::1]:8080/", includesSubdomains: false)
        #expect(v6Full.matches(host: "2001:DB8::1"))
        #expect(v6Full.matches(host: "[2001:db8::1]"))
        #expect(v6Full.chromePattern == "[2001:db8::1]")

        let idn = KeepActiveSite(host: "bücher.example", includesSubdomains: true)
        #expect(idn.matches(host: "xn--bcher-kva.example"))
        #expect(idn.matches(host: "bücher.example"))
        #expect(idn.matches(host: "sub.bücher.example"))
        #expect(idn.matches(url: "https://xn--bcher-kva.example/"))
        #expect(idn.chromePattern == "xn--bcher-kva.example")
        #expect(KeepActiveSite(host: "bücher.example", includesSubdomains: false).chromePattern == ".xn--bcher-kva.example")
        #expect(!KeepActiveSite(host: "bücher").matches(host: "bücher/evil.example"))

        // Percent-encoded whitespace/delimiters inside a URL host or raw host are rejected by parse and matches.
        #expect(KeepActiveSite.parse("https://foo%20bar.example/") == nil)
        #expect(KeepActiveSite.parse("https://foo%2fbar.example/") == nil)
        #expect(KeepActiveSite.parse("https://foo%7fbar.example/") == nil)
        #expect(KeepActiveSite.parse("https://foo%00bar.example/") == nil)
        #expect(!idn.matches(url: "https://x%2f.bücher.example/"))
        #expect(!idn.matches(url: "https://x%20.bücher.example/"))
        #expect(!idn.matches(url: "https://x%00.bücher.example/"))
        for badHost in [
            "x%2f.bücher.example", "x%20.bücher.example", "x%00.bücher.example",
            "x%3f.bücher.example", "x%40.bücher.example", "x%5c.bücher.example",
        ] {
            #expect(!idn.matches(host: badHost), "\(badHost)")
        }
        #expect(!KeepActiveSite(host: "example.com", includesSubdomains: true).matches(host: "x%2f.example.com"))

        // Chrome edit adoption preserves bracketed IPv6 entries across cycles.
        var settings = AppSettings()
        let adopted = settings.adoptChromeEdits(current: ["[::1]"], lastWritten: [])
        #expect(adopted)
        #expect(settings.keepActiveSites.map(\.host) == ["[::1]"])
        #expect(settings.chromeDiscardExceptions(current: [:], now: Date(timeIntervalSince1970: 1_800_000_000))?.keys.contains("[::1]") == true)
    }

    @Test func adaptiveDarkPlanParsesLightWebsitesAndRespectsAddresses() {
        var settings = AppSettings()
        settings.websiteAppearance = .dark
        settings.darkenWebsites = true
        settings.lightWebsites = [
            KeepActiveSite(host: ".exact.example", includesSubdomains: true),
            KeepActiveSite(host: "*.wild.example", includesSubdomains: false),
            KeepActiveSite(host: "[*.]bracket.example", includesSubdomains: false),
            KeepActiveSite(host: "https://docs.full.example/guide?x=1", includesSubdomains: true),
            KeepActiveSite(host: "  Trimmed.Example.  ", includesSubdomains: true),
            KeepActiveSite(host: "bücher.example", includesSubdomains: true),
            KeepActiveSite(host: "0.0.1", includesSubdomains: true),
            KeepActiveSite(host: "[::1]", includesSubdomains: true),
            KeepActiveSite(host: "   ", includesSubdomains: true),
        ]
        settings.adaptiveDarkSites = [
            "EXACT.EXAMPLE": true,
            "BÜCHER.EXAMPLE": true,
        ]
        let plan = settings.adaptiveDarkPlan(macDark: false)

        // `.exact.example` is exact-only (does not affect sub.exact.example) and is overridden by adaptiveDarkSites.
        #expect(plan.adapts(url: "https://exact.example/"))
        #expect(plan.adapts(url: "https://sub.exact.example/"))
        #expect(!plan.lightSubdomainHosts.contains("exact.example"))
        // `*.wild.example` and `[*.]bracket.example` override includesSubdomains=false to true.
        #expect(!plan.adapts(url: "https://wild.example/"))
        #expect(!plan.adapts(url: "https://sub.wild.example/"))
        #expect(!plan.adapts(url: "https://bracket.example/"))
        #expect(!plan.adapts(url: "https://sub.bracket.example/"))
        // Full URL, whitespace, uppercase, and trailing dot parse to clean hosts.
        #expect(!plan.adapts(url: "https://docs.full.example/other"))
        #expect(!plan.adapts(url: "https://api.docs.full.example/"))
        #expect(!plan.adapts(url: "https://trimmed.example/"))
        #expect(!plan.adapts(url: "https://sub.trimmed.example/"))
        // Unicode IDN lightWebsite matches Punycode and is overridden by Unicode adaptiveDarkSites key.
        #expect(plan.adapts(url: "https://xn--bcher-kva.example/"))
        #expect(!plan.adapts(url: "https://sub.xn--bcher-kva.example/"))
        // IP addresses never enter lightSubdomainHosts: 0.0.1 must not keep 127.0.0.1 light.
        #expect(!plan.lightSubdomainHosts.contains("0.0.1"))
        #expect(!plan.lightSubdomainHosts.contains("[::1]"))
        #expect(!plan.adapts(url: "http://0.0.1/"))
        #expect(plan.adapts(url: "http://127.0.0.1/"))
        #expect(!plan.adapts(url: "http://[::1]:3000/"))
        #expect(plan.sites["[::1]"] == false)
        // Whitespace-only entry is skipped.
        #expect(!plan.lightSubdomainHosts.contains("   "))
        #expect(plan.sites["   "] == nil)

        // Direct in-memory Unicode/uppercase adaptiveDarkSites keys agree across siteChoice, plan, and toggles.
        var direct = AppSettings()
        direct.websiteAppearance = .dark
        direct.darkenWebsites = true
        direct.adaptiveDarkSites = ["bücher.example": false]
        #expect(!direct.darkensSite(url: "https://xn--bcher-kva.example/"))
        #expect(!direct.adaptiveDarkPlan(macDark: true).adapts(url: "https://xn--bcher-kva.example/"))
        direct.toggleDarkWebsite(url: "https://xn--bcher-kva.example/")
        #expect(direct.adaptiveDarkSites == nil)
        #expect(direct.darkensSite(url: "https://xn--bcher-kva.example/"))

        var directOff = AppSettings()
        directOff.websiteAppearance = .dark
        directOff.darkenWebsites = false
        directOff.adaptiveDarkSites = ["BÜCHER.EXAMPLE": true]
        #expect(directOff.darkensSite(url: "https://xn--bcher-kva.example/"))
        #expect(directOff.adaptiveDarkPlan(macDark: true).adapts(url: "https://xn--bcher-kva.example/"))
        directOff.toggleAdaptiveDarkWebsite(url: "https://xn--bcher-kva.example/")
        #expect(directOff.adaptiveDarkSites == nil)
        #expect(!directOff.darkensSite(url: "https://xn--bcher-kva.example/"))
    }
}
