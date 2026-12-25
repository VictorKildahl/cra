import Testing
@testable import CraCore

@Suite struct PrimeVideoRulesTests {
    @Test func theSkipperRunsOnPrimeWhereUBlockFiltersRun() throws {
        #expect(PrimeVideoRules.lines(subscribed: []).isEmpty)
        var table = ScriptletTable()
        table.add(lines: PrimeVideoRules.lines(subscribed: [DesktopFilterList.ublockFiltersAddress]), trusted: false)
        #expect(table.calls(for: "www.primevideo.com") == [["hls-skip", "/interstitial/", "m.media-amazon.com/images/"]])
        #expect(table.calls(for: "www.amazon.in") == [["hls-skip", "/interstitial/", "m.media-amazon.com/images/"]])
        #expect(table.calls(for: "www.youtube.com").isEmpty)
    }
}
