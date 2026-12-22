import Foundation

/// A page's right-click menu on Safari's engine (#2209). WebKit's own menu for the page itself (no link,
/// image, selection or field under the pointer) is Back, Forward when there is somewhere to go, and Reload.
/// Arc's, like a Chromium page's in Cra (page-menu-no-reading-mode), is Back, Forward and Reload, then
/// Save As… and Print…, then View Page Source and Inspect, Back and Forward greyed when there is nowhere
/// to go. Cast… is Chromium's and stays out.
public enum WebKitPageMenu {
    public enum Row: String, CaseIterable, Sendable {
        case back, forward, reload, savePageAs, print, viewSource, inspect

        public var title: String {
            switch self {
            case .back: L10n.tr("Back")
            case .forward: L10n.tr("Forward")
            case .reload: L10n.tr("Reload")
            case .savePageAs: L10n.tr("Save As…")
            case .print: L10n.tr("Print…")
            case .viewSource: L10n.tr("View Page Source")
            case .inspect: L10n.tr("Inspect")
            }
        }
    }

    /// Arc's page menu, in its groups between separators.
    public static let groups: [[Row]] = [[.back, .forward, .reload], [.savePageAs, .print], [.viewSource, .inspect]]

    /// The identifiers of WebKit's page menu rows (WKMenuItemIdentifiersPrivate.h).
    public static let webKitPageRows: Set<String> = [
        "WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward",
        "WKMenuItemIdentifierReload", "WKMenuItemIdentifierStop",
    ]

    /// Whether WebKit's menu is the page's own: every row is one of its page rows. `identifiers` has a row's
    /// identifier, "" for a separator and "?" for a row without one. A link's, image's, selection's or
    /// field's menu has other rows and stays WebKit's.
    public static func isPageMenu(identifiers: [String]) -> Bool {
        let rows = identifiers.filter { !$0.isEmpty }
        return !rows.isEmpty && rows.allSatisfy(webKitPageRows.contains)
    }

    /// Whether the row can be picked: Back and Forward only with somewhere to go.
    public static func isEnabled(_ row: Row, canGoBack: Bool, canGoForward: Bool) -> Bool {
        switch row {
        case .back: canGoBack
        case .forward: canGoForward
        default: true
        }
    }
}
