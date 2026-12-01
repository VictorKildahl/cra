import CraCore
import Testing

/// With a space's pinned tabs collapsed into its name, a Today tab dragged onto the name pins (#1014).
struct CollapsedPinnedDropTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1014"))
    func aTodayTabDraggedOntoTheCollapsedNamePins() {
        #expect(CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .today, sameSpace: true))
        // Expanded, the pinned section is in the list and takes the drop itself: the name doesn't.
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: false, blankWindow: false, dragged: .today, sameSpace: true))
        // A Blank Window has no pinned tabs.
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: true, dragged: .today, sameSpace: true))
        // Already pinned, or a favorite, or another space's tab: nothing for the name to do.
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .pinned, sameSpace: true))
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .favorites, sameSpace: true))
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: .today, sameSpace: false))
        #expect(!CollapsedPinnedDrop.accepts(pinnedCollapsed: true, blankWindow: false, dragged: nil, sameSpace: true))
    }

    /// Picked tabs go in together, in sidebar order; two panes of one split pin that split once.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1014"))
    func picksPinOnceEachInOrder() {
        #expect(CollapsedPinnedDrop.rows(["a", "split", "split", "b"]) == ["a", "split", "b"])
        #expect(CollapsedPinnedDrop.rows([String]()) == [])
    }
}
