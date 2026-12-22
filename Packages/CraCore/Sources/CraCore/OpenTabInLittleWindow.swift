import Foundation

/// Open Tab in Little Window (GitHub #2161): the open tab's page in a Little Window, from a shortcut or the
/// command bar. Arc does this with ⌥⌘-click on a sidebar tab; Cra keeps that click for picking tabs (#922),
/// so this is the way to it there, with no key by default: people give it one in Settings ▸ Shortcuts.
/// The tab stays where it is and keeps showing what it showed.
public enum OpenTabInLittleWindow {
    /// The key action's identifier.
    public static let action = "openTabInLittleWindow"

    /// Its name in Settings ▸ Shortcuts and the command bar.
    public static let name = L10n.tr("Open Tab in Little Window")

    /// Only a browser window's open tab with a page has something to open. A Little Window in front is
    /// already one, and a tab with no page (a new, empty one) would open an empty window.
    public static func opens(tabHasPage: Bool, littleWindowInFront: Bool) -> Bool {
        tabHasPage && !littleWindowInFront
    }
}
