import CraCore
import Testing

/// Tabs picked with ⌘/⇧-click and dropped into a split end the picks, as Open in Split View on picked tabs does (#386).
struct PicksAfterDropTests {
    @Test
    func aDropIntoASplitEndsThePicks() {
        // Onto a tab's middle, which makes a split, and onto a split's row, which adds a pane.
        #expect(PicksAfterDrop.end(at: .split))
        #expect(PicksAfterDrop.end(at: .splitRow))
    }

    @Test
    func aDropIntoAListOrAFolderKeepsThePicks() {
        // The picks moved together and are still rows of the list, so they stay picked.
        #expect(!PicksAfterDrop.end(at: .slot))
        #expect(!PicksAfterDrop.end(at: .folder))
        // Let go where it changes nothing.
        #expect(!PicksAfterDrop.end(at: nil))
    }
}
