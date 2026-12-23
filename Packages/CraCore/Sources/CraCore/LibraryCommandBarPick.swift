import Foundation

/// Whether a pick in the command bar closes a Library that is open over the sidebar (`MainWindowController.handleCommit`).
/// The Library takes the place of the tab list, so a tab picked in ⌘T was in front with its row out of sight. A pick that
/// shows a tab, a space or a folder in the sidebar closes the Library; a pick that shows none there leaves it as it was.
public enum LibraryCommandBarPick {
    public enum Pick: Equatable, Sendable {
        /// An open tab, or an archived one brought back.
        case tab
        /// A page typed, searched for or picked from the history. `editsAddress`: ⌘L loads it in the tab in front, which
        /// is no new tab, as with a link clicked on the page beside the Library.
        case page(editsAddress: Bool)
        /// A space the window goes to, also with the open tab moved there.
        case space
        /// A folder shown in the sidebar.
        case folder
        /// A command, or the open tab moved to a folder: no other tab comes to the front for it.
        case other
    }

    public static func closesLibrary(_ pick: Pick) -> Bool {
        switch pick {
        case .tab, .space, .folder: return true
        case .page(let editsAddress): return !editsAddress
        case .other: return false
        }
    }
}
