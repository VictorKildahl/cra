import Foundation
import Testing
@testable import CraCore

/// Yab keeps a history of its own in history.json, longer than its Chromium history (it holds what Yab brought in from
/// other browsers too). An import from Yab brings it into the profile's Chromium history (GitHub #2108).
struct YabHistoryFileTests {
    private func pages(_ json: String) -> [WholeHistoryImport.Page] { WholeHistoryImport.yabPages(Data(json.utf8)) }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2108"))
    func aPageKeepsItsAddressTitleCountAndTime() {
        let found = pages(#"[{"url":"https://example.com/a","title":"A","count":7,"last":0,"key":"x"},"#
                          + #"{"url":"https://example.com/b","title":"B","count":2,"last":787_000_000.5,"key":"y"}]"#
                              .replacingOccurrences(of: "_", with: ""))
        // 2001-01-01 is 12,622,780,800 s after 1601-01-01, where Chromium's history counts microseconds from.
        #expect(found == [WholeHistoryImport.Page(url: "https://example.com/a", title: "A", visitCount: 7, lastVisitTime: 12_622_780_800_000_000),
                          WholeHistoryImport.Page(url: "https://example.com/b", title: "B", visitCount: 2,
                                                  lastVisitTime: 12_622_780_800_000_000 + 787_000_000_500_000)])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2108"))
    func whatHistoryCantHoldIsLeftOut() {
        let found = pages(#"[{"url":"","title":"Empty","count":1,"last":10},{"title":"No address","count":1,"last":10},"#
                          + #"{"url":"https://example.com/never","title":"Never","count":0,"last":10},"#
                          + #"{"url":"https://example.com/notime","title":"No time","count":1},"#
                          + #"{"url":"https://example.com/early","title":"Before 1601","count":1,"last":-20000000000},"#
                          + #"{"url":"https://example.com/plain","count":3,"last":10},"#
                          + #"{"url":"https://example.com/once","title":"Once","last":10}, 42, "text"]"#)
        #expect(found.map(\.url) == ["https://example.com/plain", "https://example.com/once"],
                "an entry without an address or a time, never visited, or dated before Chromium's epoch is left out")
        #expect(found.map(\.title) == ["", "Once"], "a page without a title keeps an empty one")
        #expect(found.map(\.visitCount) == [3, 1], "an entry without a count was visited once")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2108"))
    func aFileThatIsNoListGivesNothing() {
        #expect(pages("").isEmpty && pages("{}").isEmpty && pages(#"{"url":"https://example.com/"}"#).isEmpty && pages("[").isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2108"))
    func theFileItIsWrittenToIsTheOneTheEngineReads() {
        #expect(WholeHistoryImport.createPages == """
            CREATE TABLE \(WholeHistoryImport.table) (url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER)
            """)
        #expect(WholeHistoryImport.insertPage
                == "INSERT INTO \(WholeHistoryImport.table) (url, title, visit_count, typed_count, last_visit_time) VALUES (?, ?, ?, 0, ?)")
    }
}
