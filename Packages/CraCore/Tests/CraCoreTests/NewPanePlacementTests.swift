import CraCore
import Testing

struct NewPanePlacementTests {
    /// Add Split View adds the new pane at the end whichever pane has focus, as in Arc (#1112: with the left of two
    /// panes focused it went between them). Open Link in Split View still opens right after its page (#257).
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
}
