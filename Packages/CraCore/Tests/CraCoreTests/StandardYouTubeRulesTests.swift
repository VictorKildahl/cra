import Foundation
import Testing
@testable import CraCore

/// Standard blocks YouTube's ads as Brave's default does (asked on X, 7 Dec 2026): while the built-in lists are on,
/// Cra fetches uBlock filters and its Quick fixes and runs only their YouTube rules. The scenario
/// youtube-ads-standard runs it in Cra; filter-node-text-trusted-types the rewrite YouTube's rule needs.
@Suite struct StandardYouTubeRulesTests {
    @Test func theListsAreFetchedWhileTheBuiltInListsAreOn() {
        let sources = StandardYouTubeRules.sources
        #expect(sources == [DesktopFilterList.ublockFiltersAddress, DesktopFilterList.ublockQuickFixesAddress])
        #expect(StandardYouTubeRules.addresses(builtInSources: ["adaway", "anudeep"], subscribed: []) == sources)
        #expect(StandardYouTubeRules.addresses(builtInSources: ["anudeep"], subscribed: []) == sources)
        // Ad blocking off: nothing fetched.
        #expect(StandardYouTubeRules.addresses(builtInSources: [], subscribed: []).isEmpty)
        // Strict subscribes to them already, and runs them whole.
        #expect(StandardYouTubeRules.addresses(builtInSources: ["adaway"], subscribed: sources).isEmpty)
        #expect(StandardYouTubeRules.addresses(builtInSources: ["adaway"], subscribed: [sources[1]]) == [sources[0]])
        // Both of uBlock Origin's lists are ones Cra trusts, so their trusted- scriptlets run.
        #expect(sources.allSatisfy { Scriptlets.isTrusted(source: $0) })
    }

    /// uBlock Origin's quick fixes of 24 Dec 2026 for the check YouTube shows some signed-in accounts: an inline script
    /// that takes an untouched fetch out of an empty frame. A rule Cra skipped left that check working.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2667"))
    func theRulesForYouTubesCheckRun() {
        let lines = [
            #"www.youtube.com##+js(rmnt, script, 'window,"fetch"')"#,
            "www.youtube.com##+js(trusted-prevent-dom-bypass, Node.prototype.appendChild, fetch)",
            "www.youtube.com##+js(trusted-prevent-dom-bypass, Node.prototype.appendChild, Request)",
        ]
        #expect(lines.allSatisfy(StandardYouTubeRules.isYouTubeOnly))
        var table = ScriptletTable()
        table.add(lines: lines, trusted: true)
        #expect(table.calls(for: "www.youtube.com") == [
            ["remove-node-text", "script", #"window,"fetch""#],
            ["trusted-prevent-dom-bypass", "Node.prototype.appendChild", "fetch"],
            ["trusted-prevent-dom-bypass", "Node.prototype.appendChild", "Request"],
        ])
        // It reaches into a page's frames, so only a trusted list may.
        var untrusted = ScriptletTable()
        untrusted.add(lines: lines, trusted: false)
        #expect(untrusted.calls(for: "www.youtube.com").count == 1)
        #expect(!Scriptlets.runs(["trusted-prevent-dom-bypass"], trusted: true))
    }

    @Test func onlyRulesForYouTubesOwnSitesRun() {
        let text = """
        ! Lines in uBlock filters' forms.
        www.youtube.com##+js(rpnt, script, /^if \\(window\\.ytcsi/, (()=>{})();$1, sedCount, 1)
        youtube.com##+js(json-prune, playerResponse.adPlacements playerResponse.playerAds adPlacements playerAds adSlots)
        m.youtube.com,music.youtube.com,youtubekids.com,youtube-nocookie.com##+js(set, ytInitialPlayerResponse.adSlots, undefined)
        www.youtube.com##ytd-rich-item-renderer:has(> #content > ytd-ad-slot-renderer)
        youtube.com#@##player-ads
        youtube.com,~music.youtube.com##+js(set, playerResponse.adPlacements, undefined)
        viz.com##+js(set, show_youtube_preroll, false)
        youtube.com,example.com##+js(json-prune, adSlots)
        ##.ad-banner
        youtubedownloader.*##+js(nowoif)
        notyoutube.com##.ad
        ||youtube.com/youtubei/v1/get_watch?$xhr,1p,replace=/"adSlots"/"no_ads"/
        ||ads.example^
        """
        let list = DesktopHidingRules.read(text, address: DesktopFilterList.ublockQuickFixesAddress, fetched: .distantPast)
        let rules = StandardYouTubeRules.rules(list)
        #expect(rules == [
            #"www.youtube.com##+js(rpnt, script, /^if \(window\.ytcsi/, (()=>{})();$1, sedCount, 1)"#,
            "youtube.com##+js(json-prune, playerResponse.adPlacements playerResponse.playerAds adPlacements playerAds adSlots)",
            "m.youtube.com,music.youtube.com,youtubekids.com,youtube-nocookie.com##+js(set, ytInitialPlayerResponse.adSlots, undefined)",
            "www.youtube.com##ytd-rich-item-renderer:has(> #content > ytd-ad-slot-renderer)",
            "youtube.com#@##player-ads",
            "youtube.com,~music.youtube.com##+js(set, playerResponse.adPlacements, undefined)",
        ])
        // What runs on YouTube, and nowhere else.
        var table = ScriptletTable()
        table.add(lines: rules, trusted: true)
        #expect(table.calls(for: "www.youtube.com").contains { $0.first == "replace-node-text" })
        #expect(table.calls(for: "www.example.com").isEmpty)
        #expect(table.calls(for: "viz.com").isEmpty)

        let titled = "! Title: uBlock Quick Fixes\n" + text
        let standard = DesktopHidingRules.readStandard(titled, address: DesktopFilterList.ublockQuickFixesAddress,
                                                       fetched: Date(timeIntervalSince1970: 1_700_000_000),
                                                       youTube: true, popups: false)
        #expect(standard.isStandardSubset)
        #expect(standard.title == "uBlock Quick Fixes")
        #expect(standard.domains.isEmpty)
        #expect(standard.networkRules.isEmpty)
        #expect(standard.hidingRules == rules)
        #expect(CachedBlocklist(text: standard.text) == standard)
        #expect(list.compactedForStandard(youTube: true, popups: false).hidingRules == rules)
        #expect(list.compactedForStandard(youTube: true, popups: false).isStandardSubset)
    }
}
