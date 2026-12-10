import Testing
@testable import CraCore

@Suite struct ListRefreshTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func aRunningDownloadsProgressKeepsItsRowsOnScreen() {
        // A progress report changes what a row shows, not which rows there are.
        #expect(ListRefresh.inPlace(old: ["h:Today", "d:live-7", "d:a1"], new: ["h:Today", "d:live-7", "d:a1"]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func aNewOrGoneRowRebuildsTheList() {
        #expect(!ListRefresh.inPlace(old: ["h:Today", "d:a1"], new: ["h:Today", "d:live-8", "d:a1"]))
        #expect(!ListRefresh.inPlace(old: ["h:Today", "d:live-7", "d:a1"], new: ["h:Today", "d:a1"]))
        // A finished download takes its entry's id: a different row.
        #expect(!ListRefresh.inPlace(old: ["h:Today", "d:live-7"], new: ["h:Today", "d:5F1C"]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func reorderedRowsRebuildTheList() {
        #expect(!ListRefresh.inPlace(old: ["d:a", "d:b"], new: ["d:b", "d:a"]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func aRowWithoutAKeyOrAnEmptyListRebuilds() {
        #expect(!ListRefresh.inPlace(old: [nil], new: [nil]))
        #expect(!ListRefresh.inPlace(old: ["h:Today", nil], new: ["h:Today", nil]))
        #expect(!ListRefresh.inPlace(old: [], new: []))
    }
}
