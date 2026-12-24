import CraCore
import Foundation
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
import Testing

/// The iPhone runs an added list's scriptlets and procedural hiding (#2641). A paywall list showed "404 rules · 356
/// rules Cra can't use": those run on the page itself, which only the Mac did.
struct ListPageRulesTests {
    static let list = """
    ! Title: Paywall list
    ||meter.example^$script
    news.example##.paywall
    news.example##+js(set-constant, meter.locked, false)
    news.example#%#//scriptlet('abort-on-property-read', 'Paywall')
    news.example#@#+js(nowoif)
    news.example##.notice:has-text(/^Subscribe/)
    daily.*##.notice:upward(2)
    news.example##+js(trusted-set-constant, meter.count, 1)
    news.example##body:style(overflow: auto !important)
    news.example##+js(made-up-scriptlet)
    ##.notice:has-text(Subscribe)
    news.example,~shop.news.example##.promo:contains(Join)
    """

    static let ran = [
        "news.example##+js(set-constant, meter.locked, false)",
        "news.example#%#//scriptlet('abort-on-property-read', 'Paywall')",
        "news.example#@#+js(nowoif)",
        "news.example##.notice:has-text(/^Subscribe/)",
        "daily.*##.notice:upward(2)",
        "news.example,~shop.news.example##.promo:contains(Join)",
    ]

    /// They count as rules in use. What's left is what the Mac leaves out too: `trusted-` scriptlets and `:style()`
    /// from a list Cra doesn't trust, a scriptlet it doesn't have, a text rule for every site.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func scriptletsAndTextRulesAreRulesInUse() {
        let rules = BlocklistRules(text: Self.list)
        #expect(rules.pageRules == Self.ran)
        #expect(CustomBlocklist.summary(rules) == "8 rules · 4 rules Cra can’t use")
        // WebKit's rules are the ones it had before.
        #expect(rules.filters.blocking.count == 1)
        #expect(rules.filters.hiding.count == 1)

        let trusted = BlocklistRules(text: Self.list, trusted: true)
        #expect(CustomBlocklist.summary(trusted) == "10 rules · 2 rules Cra can’t use")
    }

    /// At launch they're read from the kept list by a quicker way, before the first page: the same rules come out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func theLaunchReadFindsTheSameRules() {
        for text in [Self.list, Self.list.replacingOccurrences(of: "\n", with: "\r\n"), AddedListRulesTests.mixed] {
            for trusted in [false, true] {
                #expect(ListPageRules(text: text, trusted: trusted).lines == BlocklistRules(text: text, trusted: trusted).pageRules)
            }
        }
        // Every line of a big list's shape, a tenth of its length.
        let big = SyntheticEasyList.text().split(separator: "\n").enumerated().filter { $0.offset % 10 == 0 }.map(\.element).joined(separator: "\n")
        let read = ListPageRules(text: big, trusted: false).lines
        #expect(read.count > 100)
        #expect(read == BlocklistRules(text: big).pageRules)
        #expect(ListPageRules(text: Self.list, trusted: false).lines == Self.ran)
        #expect(ListPageRules(text: "0.0.0.0 ads.example # an ad: host\n## a comment: here\n", trusted: true) == ListPageRules())
    }

    /// A list with nothing for WebKit but scriptlets isn't an empty list: its text is kept, so a launch has them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func aListOfOnlyScriptletsIsKept() {
        let rules = BlocklistRules(text: "news.example##+js(set-constant, locked, false)\n")
        #expect(rules.hasFilterRules)
        #expect(BlocklistRules.keepsRulesFile(rules))
        #expect(CustomBlocklist.summary(rules) == "1 rule")
        #expect(MobileBlocklist.customRuleLists(domains: rules.domains, filters: [rules.filters]).isEmpty, "WebKit refuses an empty rule list")
    }

    /// `!#if` blocks are read as on the Mac: a scriptlet meant for another blocker doesn't run.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func aBlockForAnotherBlockerIsLeftOut() {
        let rules = BlocklistRules(text: """
        !#include other.txt
        !#if ext_ublock
        a.example##+js(set-constant, one, 1)
        !#else
        a.example##+js(set-constant, two, 1)
        !#endif
        """)
        #expect(rules.pageRules == ["a.example##+js(set-constant, two, 1)"])
        #expect(rules.skippedRules == 1)
    }

    /// They go with Block Ads, and not on a page shown without blockers.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func theyRunWhereBlockAdsIsOn() {
        var options = MobileSiteOptions()
        options.blockAds = true
        #expect(MobilePageRules.run(on: options))
        options.blockAds = false
        #expect(!MobilePageRules.run(on: options))
        #expect(!MobilePageRules.run(on: nil))
    }

    /// Each list keeps its own trust, and a page gets the selectors for its own site.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func pagesGetTheirOwnSitesRules() throws {
        let rules = MobilePageRules(lists: [
            .init(lines: ["a.example##+js(trusted-set-constant, x, 1)"], trusted: false),
            .init(lines: ["b.example##+js(trusted-set-constant, x, 1)"], trusted: true),
            .init(lines: Self.ran, trusted: false),
        ])
        #expect(rules.scriptlets.calls(for: "a.example").isEmpty)
        #expect(rules.scriptlets.calls(for: "b.example").count == 1)
        #expect(rules.scriptlets.calls(for: "www.news.example").count == 2)

        #expect(rules.proceduralScript(for: "www.news.example", runner: "run")
                == #"(run)([".notice:has-text(\/^Subscribe\/)",".promo:contains(Join)"], globalThis)"#)
        #expect(rules.proceduralScript(for: "shop.news.example", runner: "run") == #"(run)([".notice:has-text(\/^Subscribe\/)"], globalThis)"#)
        #expect(rules.proceduralScript(for: "daily.co.uk", runner: "run") == nil)
        #expect(rules.proceduralScript(for: "daily.com", runner: "run") == #"(run)([".notice:upward(2)"], globalThis)"#)
        #expect(rules.proceduralScript(for: "other.example", runner: "run") == nil)
        #expect(rules.proceduralScript(for: nil, runner: "run") == nil)
        #expect(MobilePageRules().scriptletScript(runtime: "run", hostGate: "") == nil)
    }

    #if canImport(JavaScriptCore)
    /// The user script, made of the bundled scripts: the page's flag is answered on the list's site alone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2641")) func theUserScriptRunsOnItsSites() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../resources/blocklist").standardizedFileURL
        let runtime = try String(contentsOf: folder.appendingPathComponent("scriptlets.js"), encoding: .utf8)
        let gate = try String(contentsOf: folder.appendingPathComponent("scriptlet-host-gate.js"), encoding: .utf8)
        let rules = MobilePageRules(lists: [.init(lines: ["news.example##+js(set-constant, locked, false)"], trusted: false)])
        for hostGate in [gate, ""] {
            let script = try #require(rules.scriptletScript(runtime: runtime, hostGate: hostGate))
            for (host, locked) in [("www.news.example", false), ("other.example", true)] {
                let context = try #require(JSContext())
                context.evaluateScript("var location = { hostname: '\(host)', href: 'https://\(host)/' };")
                context.evaluateScript(script)
                #expect(context.exception == nil)
                #expect(context.evaluateScript("globalThis.locked = true; globalThis.locked")?.toBool() == locked)
            }
        }
    }
    #endif
}
