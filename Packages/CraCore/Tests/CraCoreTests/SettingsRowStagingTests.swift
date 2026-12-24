import Testing
@testable import CraCore

/// A Settings page opens with the rows in sight and draws the rest over the next frames (SettingsRowStaging).
struct SettingsRowStagingTests {
    /// Settings ▸ Design ▸ Sidebar: twenty rows with pictures under the 562 pt of page the window opens with.
    private func page(_ rows: Int, pictured: Bool = true, visible: Double = 562) -> (SettingsRowStaging, [Double]) {
        var s = SettingsRowStaging(visible: visible)
        let tops = (0..<rows).map { _ in s.place(pictured: pictured) }
        return (s, tops)
    }

    @Test func opensWithTheRowsInSight() {
        let (s, tops) = page(20)
        #expect(tops.filter(s.draws(top:)).count == 7)
        #expect(s.openedWith == 7)
        #expect(!s.done)
        // Rows without pictures are lower, so more of them are in sight; a taller window shows more.
        #expect(page(20, pictured: false).0.openedWith == 12)
        #expect(page(20, visible: 1200).0.openedWith == 15)
    }

    @Test func theRestComesAFewAtATimeUntilAllAreDrawn() {
        var (s, tops) = page(20)
        var counts: [Int] = []
        while !s.done {
            s.advance()
            counts.append(tops.filter(s.draws(top:)).count)
        }
        #expect(counts == [11, 15, 19, 20])
    }

    @Test func aShortPageIsDrawnAtOnce() {
        let (s, _) = page(4)
        #expect(s.done)
        #expect(s.openedWith == 4)
    }

    @Test func aSearchDrawsEveryRowAtOnce() {
        var (s, tops) = page(20)
        s.finish()
        #expect(s.done)
        #expect(tops.allSatisfy(s.draws(top:)))
        // A row that comes later shows at once too.
        #expect(s.draws(top: s.place(pictured: true)))
    }
}
