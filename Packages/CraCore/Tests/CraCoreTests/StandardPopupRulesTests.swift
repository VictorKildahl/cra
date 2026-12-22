import Foundation
import Testing
@testable import CraCore

/// Standard stops the ad tabs a click opens (Victor, 20 Dec 2026, after #2199): while the built-in lists are on, Cra
/// fetches EasyList and uses only its `$popup` rules. The scenario popup-filter-standard runs it in Cra.
@Suite struct StandardPopupRulesTests {
    @Test func easyListIsFetchedWhileTheBuiltInListsAreOn() {
        let easyList = "https://easylist.to/easylist/easylist.txt"
        #expect(StandardPopupRules.sources == [easyList])
        #expect(StandardPopupRules.addresses(builtInSources: ["adaway", "anudeep"], subscribed: []) == [easyList])
        #expect(StandardPopupRules.addresses(builtInSources: ["anudeep"], subscribed: []) == [easyList])
        // Ad blocking off: nothing fetched.
        #expect(StandardPopupRules.addresses(builtInSources: [], subscribed: []).isEmpty)
        // Strict subscribes to EasyList already, and runs it whole.
        #expect(StandardPopupRules.addresses(builtInSources: ["adaway"], subscribed: DesktopFilterList.strictAddresses).isEmpty)
    }

    @Test func onlyThePopupRulesRun() {
        let text = """
        ! Lines in EasyList's forms.
        ||popads.example^$popup
        ||adsterra.example^$popup,third-party
        /redirect-ad/*$popup,domain=streams.example
        @@||popads.example/allowed^$popup
        ||popads.example/off^$popup,badfilter
        ||ads.example^
        ||tracker.example^$third-party
        ##.ad-banner
        example.com##.sponsored
        """
        let list = DesktopHidingRules.read(text, address: StandardPopupRules.sources[0], fetched: .distantPast)
        #expect(StandardPopupRules.rules(list) == [
            "||popads.example^$popup",
            "||adsterra.example^$popup,third-party",
            "/redirect-ad/*$popup,domain=streams.example",
            "@@||popads.example/allowed^$popup",
            "||popads.example/off^$popup,badfilter",
        ])
        let filters = PopupFilters(lines: StandardPopupRules.rules(list))
        #expect(filters.blocks(url: "https://cdn.popads.example/serve", opener: "https://streams.example/watch"))
        #expect(filters.blocks(url: "https://adsterra.example/go", opener: "https://streams.example/watch"))
        #expect(!filters.blocks(url: "https://popads.example/allowed", opener: "https://streams.example/watch"))
        // A network rule isn't one for pop-ups: a tab to ads.example still opens.
        #expect(!filters.blocks(url: "https://ads.example/page", opener: "https://streams.example/watch"))

        let titled = "! Title: EasyList\n" + text
        let standard = DesktopHidingRules.readStandard(titled, address: StandardPopupRules.sources[0],
                                                       fetched: Date(timeIntervalSince1970: 1_700_000_000),
                                                       youTube: false, popups: true)
        #expect(standard.isStandardSubset)
        #expect(standard.title == "EasyList")
        #expect(standard.domains.isEmpty)
        #expect(standard.hidingRules.isEmpty)
        #expect(standard.networkRules == StandardPopupRules.rules(list))
        #expect(CachedBlocklist(text: standard.text) == standard)
        #expect(list.compactedForStandard(youTube: false, popups: true).networkRules == standard.networkRules)
        #expect(list.compactedForStandard(youTube: false, popups: true).isStandardSubset)
    }
}
