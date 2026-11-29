import CraCore
import Foundation
import Testing

/// What a page taking the keyboard focus does to the window's selection (GitHub #923).
struct PageFocusSelectionTests {
    static let left = UUID(), empty = UUID(), other = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/923"))
    func aPaneTakingTheFocusWhileTheBarIsOpenLeavesTheSelection() {
        // ⌘T → Add Split View: the bar closing focused the page in front, whose focus arrives after the new pane
        // is selected. Selecting its pane again sent the address typed next to a new tab.
        #expect(PageFocusSelection.of(focused: Self.left, shown: Self.empty, panes: [Self.left, Self.empty],
                                      commandBarOpen: true, inPictureInPicture: false) == .none)
    }

    @Test func aClickIntoAnotherPaneSelectsIt() {
        // Arc's focusedContentID follows the click; a click outside the bar closes it first.
        #expect(PageFocusSelection.of(focused: Self.left, shown: Self.empty, panes: [Self.left, Self.empty],
                                      commandBarOpen: false, inPictureInPicture: false) == .selectPane)
    }

    @Test func theShownPaneChangesNothing() {
        #expect(PageFocusSelection.of(focused: Self.left, shown: Self.left, panes: [Self.left, Self.empty],
                                      commandBarOpen: false, inPictureInPicture: false) == .none)
    }

    @Test func aHiddenPageInPictureInPictureComesBack() {
        // The Picture in Picture window's "back to tab" button, with or without the bar.
        #expect(PageFocusSelection.of(focused: Self.other, shown: Self.left, panes: [Self.left],
                                      commandBarOpen: false, inPictureInPicture: true) == .bringBack)
        #expect(PageFocusSelection.of(focused: Self.other, shown: Self.left, panes: [Self.left],
                                      commandBarOpen: true, inPictureInPicture: true) == .bringBack)
    }

    @Test func anyOtherHiddenPageChangesNothing() {
        #expect(PageFocusSelection.of(focused: Self.other, shown: Self.left, panes: [Self.left],
                                      commandBarOpen: false, inPictureInPicture: false) == .none)
    }
}
