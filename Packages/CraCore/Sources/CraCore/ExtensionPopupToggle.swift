import Foundation

/// Running an extension's action while its popup is open closes the popup, whichever way it is run: its button, its
/// keyboard shortcut or the command bar's "Extension: <name>" row, as Chrome's toolbar action does. Each way closed only
/// the popup it had opened, and the command bar's row, whose bar took the popup's focus and closed it as it came up,
/// opened it again (#1654, mareszhar).
public enum ExtensionPopupToggle {
    /// Whether running `requested`'s action closes its popup rather than opening it: its popup is the one `shown`, or,
    /// from the command bar, was the one shown as the bar came up over it.
    public static func closes(requested: String, shown: String?) -> Bool {
        !requested.isEmpty && shown == requested
    }
}
