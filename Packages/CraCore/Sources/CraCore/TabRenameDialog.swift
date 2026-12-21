import Foundation

/// Arc's Rename Tab… dialog for a favorite (GitHub #1372, the reporter's recording of Arc beside Cra): a favorite's tile
/// shows no name to edit in place, so its menu's Rename… asks in a card titled "Rename Tab…" with a field holding the name,
/// Cancel with its ESC key and a blue Rename with its ↩ key. The name stays with the tab: dragged from Favorites to Pinned
/// it shows on the row. Rows (Today, Pinned, folders) keep renaming in place.
public enum TabRenameDialog {
    public static let title = L10n.tr("Rename Tab…")

    public static let actions = [DialogAction(L10n.tr("Rename")), .cancel]

    /// Whether Rename… asks in the dialog: on a favorite, which has no row to rename in.
    public static func asks(isFavorite: Bool) -> Bool { isFavorite }

    public enum Outcome: Equatable {
        /// Nothing to save.
        case keep
        /// The tab's own name, nil for the page's title again (an emptied field, as in place).
        case rename(String?)
    }

    /// What Rename does with the field's `input`, which opened on `shown`, the name the tab showed then: the same name
    /// changes nothing (so a page title isn't made the tab's own), an empty field goes back to the page's title.
    public static func outcome(_ input: String, shown: String, hasOwnName: Bool) -> Outcome {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return hasOwnName ? .rename(nil) : .keep }
        return name == shown ? .keep : .rename(name)
    }
}
