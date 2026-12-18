import Foundation

/// Chromium's own pages under Cra's name, as Arc shows its `arc://` (giladgd, #944): `chrome://settings` reads
/// `cra://settings` wherever Cra writes an address, and `cra://settings` typed in the command bar opens it. Only
/// what is shown and what is typed change: the page is still Chromium's `chrome://` one, and a typed `cra://` never
/// reaches Cra's own command URLs (cra://open, cra://debug), which pages and typing can't use (2026-10-27).
public enum ChromePageAddress {
    public static let chromePrefix = "chrome://"
    public static let craPrefix = "cra://"

    /// `url` as Cra shows it: a Chromium page under `cra://`, a Punycode host in Unicode where that is safe
    /// (IDNDisplay, #1148), anything else as it is.
    public static func display(_ url: String) -> String {
        guard url.lowercased().hasPrefix(chromePrefix) else { return IDNDisplay.url(url) }
        return craPrefix + url.dropFirst(chromePrefix.count)
    }

    public static let arcPrefix = "arc://"

    /// Typed `cra://<page>` is the Chromium page's address, and so is Arc's `arc://<page>` (#1768): an address from Arc's
    /// history or from habit opens the same page. Anything else is left to the rest of the typed-URL rules.
    public static func typed(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.hasPrefix(craPrefix) { return chromePrefix + text.dropFirst(craPrefix.count) }
        if lower.hasPrefix(arcPrefix) { return chromePrefix + text.dropFirst(arcPrefix.count) }
        return text
    }

    /// The command bar's query matched against shown addresses: a typed `chrome://` finds what shows as `cra://`.
    public static func query(_ q: String) -> String {
        q.lowercased().hasPrefix(chromePrefix) ? craPrefix + q.dropFirst(chromePrefix.count) : q
    }
}
