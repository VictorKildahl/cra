import Foundation

/// What a page taking the keyboard focus does to the window's selection. In a split, a click into another pane
/// focuses it and its pane is selected (Arc: focusedContentID follows the click). While the ⌘T bar is open the bar
/// has the keys, so a pane's page taking the focus changes nothing: closing the bar for "Add Split View" handed the
/// focus to the page in front, which said so just after the new, empty pane was selected, and selecting its pane
/// again sent the address typed next to a new tab (GitHub #923). A click outside the bar closes it first.
public enum PageFocusSelection {
    public enum Outcome: Equatable, Sendable {
        case none
        /// Another pane on screen: it becomes the selected one.
        case selectPane
        /// A hidden page in Picture in Picture (its "back to tab" button): its tab comes back to the front.
        case bringBack
    }

    /// - Parameters:
    ///   - focused: the tab whose page took the focus.
    ///   - shown: the pane the window has focused.
    ///   - panes: the panes on screen.
    public static func of(focused: UUID, shown: UUID?, panes: [UUID], commandBarOpen: Bool, inPictureInPicture: Bool) -> Outcome {
        guard focused != shown else { return .none }
        if panes.contains(focused) { return commandBarOpen ? .none : .selectPane }
        return inPictureInPicture ? .bringBack : .none
    }
}
