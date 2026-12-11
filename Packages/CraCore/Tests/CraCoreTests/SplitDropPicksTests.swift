import CraCore
import Foundation
import Testing

/// Tabs picked with ⌘/⇧-click and dragged onto a tab's middle or a split's row all go into the split, or none does, as
/// Open in Split View on picked tabs takes them all or is dimmed past the split's most panes (#386).
struct SplitDropPicksTests {
    private let a = UUID(), b = UUID(), c = UUID(), target = UUID()

    @Test
    func everyPickGoesIntoTheSplitInSidebarOrderOnTheSideItWasLetGo() {
        // Let go on the left half of the row: the picks before the tab, in sidebar order.
        #expect(SplitDropPicks.panes(picks: [a, b, c], onto: target, leading: true) == [a, b, c, target])
        // On the right half: after it.
        #expect(SplitDropPicks.panes(picks: [a, b, c], onto: target, leading: false) == [target, a, b, c])
        // One tab dragged with nothing picked makes the split of two it always made.
        #expect(SplitDropPicks.panes(picks: [a], onto: target, leading: false) == [target, a])
    }

    @Test
    func theTabLetGoOnIsNeverAPaneTwice() {
        #expect(SplitDropPicks.panes(picks: [a, target, b], onto: target, leading: true) == [a, b, target])
    }

    @Test
    func picksThatDoNotAllFitTheSplitGoNowhere() {
        // A tab's middle: the tab and three picks make Arc's four panes; four picks would make five.
        #expect(SplitDropPicks.fit(3, into: 1, limit: SplitPaneLimit.arc))
        #expect(!SplitDropPicks.fit(4, into: 1, limit: SplitPaneLimit.arc))
        // A split's row with two panes takes two more picks, not three.
        #expect(SplitDropPicks.fit(2, into: 2, limit: SplitPaneLimit.arc))
        #expect(!SplitDropPicks.fit(3, into: 2, limit: SplitPaneLimit.arc))
        // "More than four panes in a split" on: eight.
        #expect(SplitDropPicks.fit(6, into: 2, limit: SplitPaneLimit.more))
        // A full split takes no tab at all, as before (#498).
        #expect(!SplitDropPicks.fit(1, into: SplitPaneLimit.arc, limit: SplitPaneLimit.arc))
    }
}
