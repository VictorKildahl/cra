import Foundation

/// Whether a page Chrome reports (DevTools' Target.targetInfoChanged) is an extension's popup page, so Cra waits for
/// the popup's window while that page loads and frames it (ExtensionActions, ExtensionPopupPlacement). A popup page
/// counts by its path: its query and its `#fragment` are the extension's own. Bitwarden sets its popup to
/// "popup/index.html#/" (chrome.action.setPopup), and until 1.0 Cra skipped every popup address with a fragment: it
/// stopped looking 3 s after the click, and Bitwarden's slower opens came up bare where Chrome put them, with no title
/// bar or lights (#1710).
public enum ExtensionPopupPage {
    /// `address`: the page's URL as Chrome reports it. `extensionID`: the extension it is checked against.
    /// `popupPath`: the extension's popup as its manifest names it (`action.default_popup`), which may have a query
    /// or a fragment of its own.
    public static func isPopup(address: String, extensionID: String, popupPath: String) -> Bool {
        guard let url = URL(string: address), url.scheme == "chrome-extension", url.host == extensionID else { return false }
        return trimmed(url.path) == trimmed(path(of: popupPath)) && !trimmed(url.path).isEmpty
    }

    /// The path part of a manifest's popup ("popup.html?x=1#/" → "popup.html").
    private static func path(of popup: String) -> String {
        String(popup.prefix { $0 != "?" && $0 != "#" })
    }

    private static func trimmed(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
