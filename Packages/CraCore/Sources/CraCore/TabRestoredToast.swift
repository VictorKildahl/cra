import Foundation

/// What Arc's toast says after Restore in Library ▸ Archived Tabs. Arc 1.176 leaves the Library up and
/// says where the tab went, "Tab restored to <space>. Click to view." (its `tabUnarchived` toast, "Toast
/// indicating that a tab was unarchived and put back in a space, with a prompt to view it"); a click on it
/// shows the tab in that space.
public enum TabRestoredToast {
    /// The toast's text for a tab put back in the space named `spaceTitle`. A space with no name is
    /// "Space", as Cra calls it elsewhere (FolderMoveTarget).
    public static func text(spaceTitle: String) -> String {
        let space = spaceTitle.isEmpty ? L10n.tr("Space") : spaceTitle
        return L10n.tr("Tab restored to \(space). Click to view.")
    }
}
