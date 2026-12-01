import CraCore
import Testing

/// A tab dragged with ⌥ held is copied where it's let go, as in Arc 1.175 (#1067).
struct SidebarOptionDropTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1067"))
    func anOptionDraggedTabIsCopiedIntoASlotOrAFolder() {
        // ⌥ held: macOS leaves the drag copy and takes move away.
        #expect(SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: .slot))
        #expect(SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 0, place: .folder))
        // No ⌥: the drag allows both, and the tab moves.
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: true, draggedIsTab: true, picked: 1, place: .slot))
        // ⌘ held narrows it to generic: no copy.
        #expect(!SidebarOptionDrop.copies(allowsCopy: false, allowsMove: false, draggedIsTab: true, picked: 1, place: .slot))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1067"))
    func foldersSplitsPicksAndCombiningMoveAsBefore() {
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: false, picked: 1, place: .slot))
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 3, place: .slot))
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: .split))
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: .splitRow))
        // Let go where it changes nothing (next to itself): nothing to copy.
        #expect(!SidebarOptionDrop.copies(allowsCopy: true, allowsMove: false, draggedIsTab: true, picked: 1, place: nil))
    }
}
