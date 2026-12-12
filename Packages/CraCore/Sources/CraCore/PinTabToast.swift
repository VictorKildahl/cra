import Foundation

/// What Arc's toast says after Pin/Unpin Tab (⌘D) moves the tab, GitHub #1503. Arc 1.177's strings, read from its
/// binary (11 Dec 2026): "Pinned Tab to <space>" ("Letting user know the current tab has been pinned to a space.") and
/// "Un-Pinned Tab from <space>" ("…has been unpinned from a space."), in the toast that says "Cannot Add New Pane".
public enum PinTabToast {
    /// The toast's text once the tab is `pinned` (or unpinned) in the space named `spaceTitle`. A space with no name
    /// is "Space", as Cra calls it elsewhere (TabRestoredToast).
    public static func text(pinned: Bool, spaceTitle: String) -> String {
        let space = spaceTitle.isEmpty ? "Space" : spaceTitle
        return pinned ? "Pinned Tab to \(space)" : "Un-Pinned Tab from \(space)"
    }
}
