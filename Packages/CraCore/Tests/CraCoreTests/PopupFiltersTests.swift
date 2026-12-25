import CraCore
import Foundation
import Testing

/// A page that opens an ad in a new tab when you click anywhere on it: Chromium's pop-up blocker lets it through, since a
/// click asked. Lists stop it with `$popup` rules (EasyList has about 2,800), which Cra used to skip.
struct PopupFiltersTests {
    @Test func aListedHostIsBlockedWithItsSubdomains() {
        let filters = PopupFilters(lines: ["||popads.example^$popup", "||ads.example^"])
        #expect(filters.blocks(url: "https://popads.example/serve?id=1", opener: "https://news.example/"))
        #expect(filters.blocks(url: "https://cdn.popads.example/", opener: "https://news.example/"))
        #expect(!filters.blocks(url: "https://notpopads.example/", opener: "https://news.example/"))
        // A rule without `$popup` is for a page's own requests, not the tabs it opens (as in uBlock Origin).
        #expect(!filters.blocks(url: "https://ads.example/", opener: "https://news.example/"))
    }

    @Test func pathsAndWildcardsMatchTheAddress() {
        let filters = PopupFilters(lines: ["/afu.php?zoneid=$popup", "|https://*.example/go/out^$popup,third-party"])
        #expect(filters.blocks(url: "https://cdn.example/afu.php?zoneid=42", opener: "https://site.example/"))
        #expect(filters.blocks(url: "https://track.example/go/out?u=1", opener: "https://site.test/"))
        // third-party: a site's own tab to itself is left alone.
        #expect(!filters.blocks(url: "https://track.example/go/out?u=1", opener: "https://shop.track.example/"))
    }

    @Test func domainLimitsWhichOpenersAreChecked() {
        let filters = PopupFilters(lines: ["||out.example^$popup,domain=streams.example|~ok.streams.example"])
        #expect(filters.blocks(url: "https://out.example/", opener: "https://www.streams.example/watch"))
        #expect(!filters.blocks(url: "https://out.example/", opener: "https://ok.streams.example/"))
        #expect(!filters.blocks(url: "https://out.example/", opener: "https://other.example/"))
    }

    @Test func exceptionsAndImportant() {
        let filters = PopupFilters(lines: [
            "||ads.example^$popup", "@@||ads.example^$popup,domain=shop.example",
            "||hard.example^$popup,important", "@@||hard.example^$popup",
            "||gone.example^$popup", "||gone.example^$popup,badfilter",
        ])
        #expect(filters.blocks(url: "https://ads.example/", opener: "https://news.example/"))
        #expect(!filters.blocks(url: "https://ads.example/", opener: "https://shop.example/"))
        #expect(filters.blocks(url: "https://hard.example/", opener: "https://news.example/"))
        #expect(!filters.blocks(url: "https://gone.example/", opener: "https://news.example/"))
    }

    /// Blocking and exception rules share every field except `@@`, so deduplication and `$badfilter` keep them separate.
    @Test func matchingExceptionAndBadfilterKeepBlockAndAllowSeparate() {
        let blockThenAllow = PopupFilters(lines: ["||ads.example^$popup", "@@||ads.example^$popup"])
        #expect(!blockThenAllow.blocks(url: "https://ads.example/", opener: "https://news.example/"))

        let allowThenBlock = PopupFilters(lines: ["@@||first.example^$popup", "||first.example^$popup"])
        #expect(!allowThenBlock.blocks(url: "https://first.example/", opener: "https://news.example/"))

        let blockBadfilter = PopupFilters(lines: [
            "@@||ok.example^$popup", "||ok.example^$popup", "||ok.example^$popup,badfilter",
        ])
        #expect(!blockBadfilter.blocks(url: "https://ok.example/", opener: "https://news.example/"))

        let blockBadfilterWithSubrule = PopupFilters(lines: [
            "||sub.ok.example^$popup", "@@||ok.example^$popup", "||ok.example^$popup", "||ok.example^$popup,badfilter",
        ])
        #expect(!blockBadfilterWithSubrule.blocks(url: "https://sub.ok.example/", opener: "https://news.example/"))

        let allowBadfilter = PopupFilters(lines: [
            "||keep.example^$popup", "@@||keep.example^$popup", "@@||keep.example^$popup,badfilter",
        ])
        #expect(allowBadfilter.blocks(url: "https://keep.example/", opener: "https://news.example/"))
    }

    /// An option Cra doesn't understand could narrow the rule in a way it can't see; the whole rule is left out.
    @Test func unknownOptionsDropTheRule() {
        let filters = PopupFilters(lines: ["||x.example^$popup,redirect=noop.js", "/^https?:\\/\\/re\\.example/$popup"])
        #expect(filters.isEmpty)
    }

    /// Fetched lists keep their `$popup` rules with the network rules, and count them as rules Cra uses.
    @Test func fetchedListsKeepPopupRules() {
        let list = DesktopHidingRules.read("""
        ||popads.example^$popup
        ||ads.example^$script
        """, address: "https://lists.example/abp.txt", fetched: .distantPast)
        #expect(list.networkRules.contains("||popads.example^$popup"))
        #expect(list.skippedRules == 0)
        #expect(PopupFilters(lines: list.networkRules).blocks(url: "https://popads.example/", opener: "https://a.example/"))
    }

    /// The prefilter that skips non-popup lines still passes mixed-case `$PopUp` rules and `$popup,badfilter` lines.
    @Test func mixedCasePopupAndBadfilterLinesStillCount() {
        let lines = [
            "",
            "popup",
            "||ads.example^$script",
            "||mixed.example^$PopUp",
            "||disabled.example^$PopUp",
            "||disabled.example^$popup,badfilter",
        ]
        let filters = PopupFilters(lines: lines)
        #expect(filters.blocks(url: "https://mixed.example/", opener: "https://news.example/"))
        #expect(!filters.blocks(url: "https://disabled.example/", opener: "https://news.example/"))
        #expect(!filters.blocks(url: "https://ads.example/", opener: "https://news.example/"))

        let list = DesktopHidingRules.read(lines.joined(separator: "\n"), address: "https://lists.example/abp.txt", fetched: .distantPast)
        #expect(StandardPopupRules.rules(list) == [
            "||mixed.example^$PopUp",
            "||disabled.example^$PopUp",
            "||disabled.example^$popup,badfilter",
        ])
    }
}
