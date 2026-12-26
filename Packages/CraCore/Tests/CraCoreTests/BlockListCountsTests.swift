import CraCore
import Foundation
import Testing

/// Settings ▸ Privacy ▸ Block lists shows how many rules each list has and how many are in use
/// (WhatsApp report, 26 Nov 2026: "add block lists with more details, like how many rules").
struct BlockListCountsTests {
    private let abp = """
    [Adblock Plus 2.0]
    ! Title: Fixture
    ||ads.example^
    ||tracker.example^$third-party
    ||cdn.example/banner/*$script
    @@||ads.example/consent.js$script,domain=news.example
    ##.ad-banner
    news.example##.sponsored
    news.example#?#div:has(> .ad)
    /ads-*$redirect=noop.js
    """

    @Test func anAdblockListCountsEachRuleOnceWithChromiumNetworkRules() {
        let list = DesktopHidingRules.read(abp, address: "https://lists.example/abp.txt", fetched: .distantPast)
        let count = BlockListCount(list, networkRules: true)
        // Four network rules (two domains among them, not counted twice) and two hiding rules.
        #expect(count.applied == 6)
        #expect(count.skipped == 2)
        #expect(count.summary == "6 rules · 2 Cra can’t use")
    }

    @Test func withoutNetworkRulesOnlyDomainsAndHidingApply() {
        let list = DesktopHidingRules.read(abp, address: "https://lists.example/abp.txt", fetched: .distantPast)
        // tracker.example and two hiding rules: ads.example has an exception, so the domain blocker leaves it.
        #expect(BlockListCount(list, networkRules: false).applied == 3)
    }

    @Test func aHostsListCountsItsDomains() {
        let list = DesktopHidingRules.read("""
        # Title: Hosts
        0.0.0.0 a.example
        0.0.0.0 b.example
        127.0.0.1 localhost
        c.example
        """, address: "https://lists.example/hosts", fetched: .distantPast)
        #expect(BlockListCount(list, networkRules: true) == BlockListCount(applied: 3))
        #expect(BlockListCount(list, networkRules: true).summary == "3 rules")
    }

    @Test func aKeptCopyCountsAsTheFetchedOne() throws {
        let fetched = DesktopHidingRules.read(abp, address: "https://lists.example/abp.txt", fetched: Date(timeIntervalSince1970: 1_700_000_000))
        let kept = try #require(CachedBlocklist(text: fetched.text))
        #expect(BlockListCount(kept, networkRules: true) == BlockListCount(fetched, networkRules: true))
    }

    /// #849 asked for rule counts, a warning when Chromium's 30,000 dynamic rules run out, and a box for one's own
    /// rules. Each list shows its rules and the ones Cra can't use; a hosts list of 100,000 domains is 100 grouped
    /// network rules, far under the limit, so nothing is cut silently (BlockLists names the count above it and keeps
    /// the last accepted set); My filters is the box.
    @Test(.bug("https://github.com/crabrowser/cra/issues/849"))
    func countsShowAndBigDomainListsStayUnderChromiumsLimit() {
        let list = DesktopHidingRules.read(abp, address: "https://lists.example/abp.txt", fetched: .distantPast)
        #expect(BlockListCount(list, networkRules: true).summary == "6 rules · 2 Cra can’t use")
        let domains = (1...100_000).map { "ads\($0).example" }
        let rules = DesktopNetworkRules.compile(domains: domains, lines: [])
        #expect(rules.count == 100)
        #expect(rules.count < DesktopNetworkRules.dynamicRuleLimit)
        #expect(DesktopNetworkRules.dynamicRuleLimit == 30_000)
    }

    @Test func summariesReadAsNumbers() {
        #expect(BlockListCount(applied: 0).summary == "")
        #expect(BlockListCount(applied: 1).summary == "1 rule")
        #expect(BlockListCount(applied: 48_210, skipped: 3_102).summary == "48,210 rules · 3,102 Cra can’t use")
        #expect(BlockListCount.inUse(rules: 26_332, lists: 2) == "In use: 26,332 rules from 2 lists.")
        #expect(BlockListCount.inUse(rules: 5, lists: 1) == "In use: 5 rules from 1 list.")
        #expect(BlockListCount.inUse(rules: 0, lists: 0) == "No block list is in use.")
    }

    @Test func theTotalCountsADomainOnceAcrossLists() {
        let hosts = DesktopHidingRules.read("a.example\nb.example\n", address: "https://lists.example/one", fetched: .distantPast)
        let more = DesktopHidingRules.read("b.example\nc.example\n##.ad\n", address: "https://lists.example/two", fetched: .distantPast)
        let total = BlockListCount.total(builtIn: [["a.example", "z.example"]], lists: [hosts, more], networkRules: true)
        // a, b, c, z and one hiding rule.
        #expect(total == 5)
    }

    @Test func sharedBuiltInHidingRulesCountOnceAcrossSources() {
        let list = DesktopHidingRules.read("##.ad-container", address: "", fetched: .distantPast)
        let builtIn = ["##.ad-container", "##.dfp-slot"]
        for networkRules in [true, false] {
            #expect(BlockListCount.total(builtIn: [], builtInHiding: builtIn, lists: [list], networkRules: networkRules) == 2)
            #expect(BlockListCount.total(builtIn: [], builtInHiding: [], lists: [list], networkRules: networkRules) == 1)
        }
    }

    @Test func pageRulesClassifyScriptletsAndStyleByTrust() {
        let hiding = [
            "##.ad-banner",
            "youtube.com##+js(json-prune, adSlots)",
            "youtube.com##+js(trusted-set-constant, ad, false)",
            "youtube.com##+js(unknown-scriptlet, x)",
            "youtube.com#@#+js(json-prune, adSlots)",
            "example.com##article:style(display:none)",
            "example.com#?#article:style(display:none)",
            "example.com#@#article:style(display:none)",
            "example.com#@?#article:style(display:none)",
            "example.com#%#article:style(display:none)",
            "bad:style(,example.com##div:has-text(Ad)",
            "bad#x:style(,example.com##div:has-text(Ad)",
            "example.com#x",
        ]
        let untrusted = CachedBlocklist(
            url: "https://lists.example/untrusted.txt",
            fetched: .distantPast,
            hidingRules: hiding
        )
        let trusted = CachedBlocklist(
            url: DesktopFilterList.ublockFiltersAddress,
            fetched: .distantPast,
            hidingRules: hiding
        )

        let untrustedPage = BlockListCount.pageRules(untrusted)
        let trustedPage = BlockListCount.pageRules(trusted)
        // Untrusted keeps plain CSS, non-trusted scriptlet, scriptlet exception, bad:style( in domains + valid procedural,
        // and plain non-style line. bad#x:style( has a "#" before the marker: no list of domains, so no rule.
        #expect(untrustedPage.used.count == 5)
        #expect(untrustedPage.unused == hiding.count - 5)
        #expect(BlockListCount(untrusted, networkRules: true) == BlockListCount(applied: untrustedPage.used.count, skipped: untrustedPage.unused))

        // Trusted additionally runs trusted-set-constant and the 4 valid :style() cosmetic markers.
        #expect(trustedPage.used.count == 10)
        #expect(trustedPage.unused == hiding.count - 10)
        #expect(BlockListCount(trusted, networkRules: true) == BlockListCount(applied: trustedPage.used.count, skipped: trustedPage.unused))

        // Total deduplicates shared rules across lists.
        let total = BlockListCount.total(builtIn: [["a.example"]], builtInHiding: ["##.ad-banner"], lists: [untrusted, trusted], networkRules: true)
        #expect(total == 1 + trustedPage.used.count)
    }
}
