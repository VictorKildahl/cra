import CraCore
import Testing

struct NewPanePlacementTests {
    /// Add Split View adds the new pane at the end whichever pane has focus, as in Arc (#1112: with the left of two
    /// panes focused it went between them).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1112"))
    func addSplitViewAddsAtTheEnd() {
        for count in 1...4 {
            for anchor in 0..<count {
                #expect(NewPanePlacement.end.index(anchor: anchor, count: count) == count, "the end, focus on pane \(anchor) of \(count)")
                #expect(NewPanePlacement.afterAnchor.index(anchor: anchor, count: count) == anchor + 1)
                #expect(NewPanePlacement.beforeAnchor.index(anchor: anchor, count: count) == anchor)
            }
        }
    }

    /// Open Link in Split View and ⌥-click add the link's pane at the end too, as in Arc 1.175.0 (measured 3 Dec 2026:
    /// A | B, focus on A, the link gave A | B | C). Cra put it right after its page (#1112, neoswallow).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1112"))
    func openLinkInSplitAddsAtTheEnd() {
        #expect(NewPanePlacement.openLink == .end)
        #expect(NewPanePlacement.openLink.index(anchor: 0, count: 2) == 2, "from the left of two, after the right one")
    }
}
