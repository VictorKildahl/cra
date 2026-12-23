import CraCore
import Testing

/// A tab picked in the command bar with the Library open stayed out of sight: the Library covers the tab list.
struct LibraryCommandBarPickTests {
    @Test(arguments: [LibraryCommandBarPick.Pick.tab, .page(editsAddress: false), .space, .folder])
    func aPickThatShowsSomethingInTheSidebarClosesTheLibrary(pick: LibraryCommandBarPick.Pick) {
        #expect(LibraryCommandBarPick.closesLibrary(pick))
    }

    /// A command may be the Library's own (View Downloads), and ⌘L loads in the tab already in front.
    @Test(arguments: [LibraryCommandBarPick.Pick.other, .page(editsAddress: true)])
    func anyOtherPickLeavesTheLibraryAlone(pick: LibraryCommandBarPick.Pick) {
        #expect(!LibraryCommandBarPick.closesLibrary(pick))
    }
}
