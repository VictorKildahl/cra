import Foundation
import Testing
@testable import CraCore

/// #2724: on adnkronos.com a ⌘-click on a headline loaded it in the same tab. The script of a full-page ad took the
/// click, and Standard blocked only the ad. The scenario ad-script-takes-click runs it in Cra.
@Suite struct StandardNetworkRulesTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2724")) func theFullPageAdsScriptIsBlockedAndNothingElseOfItsCompany() throws {
        let rules = DesktopNetworkRules.compile(domains: ["ads.example"], lines: StandardNetworkRules.lines(builtInSources: ["adaway"]))
        #expect(rules.count == 2)
        let rule = try #require(rules.first { $0.condition.urlFilter != nil })
        #expect(rule.action.type == "block")
        #expect(rule.condition.urlFilter == "||evolutionadv.it/evo-vignetta")
        #expect(rule.condition.resourceTypes == ["script"])
        #expect(rule.condition.domainType == "thirdParty")

        let filters = FilterList(text: StandardNetworkRules.lines.joined(separator: "\n"))
        #expect(filters.skippedRules == 0)
        #expect(filters.blocks(url: "https://assets.evolutionadv.it/evo-vignetta-min.js", onPage: "www.adnkronos.com"))
        // Its loader and its video player's scripts stay.
        #expect(!filters.blocks(url: "https://assets.evolutionadv.it/adnkronos_com/adnkronos_com.new.js", onPage: "www.adnkronos.com"))
        #expect(!filters.blocks(url: "https://assets.evolutionadv.it/optiload/5.x.x/optiload_video.min.js", onPage: "www.adnkronos.com"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2724")) func adBlockingOffBlocksNothing() {
        #expect(StandardNetworkRules.lines(builtInSources: []).isEmpty)
    }

    /// An iPad with a keyboard has the same ⌘-click.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2724")) func theIPhonesOwnRulesHaveTheSameLines() throws {
        let own = try FilterListTests.repoFile("resources/blocklist/filters.txt").split(separator: "\n").map(String.init)
        for line in StandardNetworkRules.lines { #expect(own.contains(line)) }
    }
}
