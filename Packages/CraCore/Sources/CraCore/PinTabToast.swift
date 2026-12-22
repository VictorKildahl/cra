import Foundation

/// What Arc's toast says after Pin/Unpin Tab (⌘D) moves the tab, GitHub #1503. Arc 1.177's strings, read from its
/// binary (11 Dec 2026): "Pinned Tab to <space>" ("Letting user know the current tab has been pinned to a space.") and
/// "Un-Pinned Tab from <space>" ("…has been unpinned from a space."), in the toast that says "Cannot Add New Pane".
public enum PinTabToast {
    /// The toast's text once the tab is `pinned` (or unpinned) in the space named `spaceTitle`. A space with no name
    /// is "Space", as Cra calls it elsewhere (TabRestoredToast).
    public static func text(pinned: Bool, spaceTitle: String) -> String {
        let space = spaceTitle.isEmpty ? L10n.tr("Space") : spaceTitle
        return pinned ? L10n.tr("Pinned Tab to \(space)") : L10n.tr("Un-Pinned Tab from \(space)")
    }

    /// The toast after the command bar's "Pin to <space> / <folder>" puts the tab in the folder named `folderTitle`:
    /// Arc 1.177's "Pinned to " ("Letting user know the current tab has been added to a list", Arc's word for a
    /// folder), with the folder's own name. A folder with no name is "Folder".
    public static func text(folderTitle: String) -> String {
        let folder = folderTitle.isEmpty ? L10n.tr("Folder") : folderTitle
        return L10n.tr("Pinned to \(folder)")
    }
}
