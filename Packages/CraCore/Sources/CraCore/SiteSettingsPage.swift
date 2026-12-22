import Foundation

/// Chromium's settings page for the site a page is on, which the Site Control Center opens (All Site Settings in its
/// "…" menu, "More" on its Settings header). Arc opens it in a Peek over the page, not a tab of its own (#1815).
public enum SiteSettingsPage {
    /// It opens in a Peek.
    public static let opensInPeek = true

    /// Whether it opens in a Peek when the Site Control Center it came from is a Peek's (`fromPeek`) or a tab's. From a
    /// Peek it opens in a new tab: a Peek in its place would close the Peek the person was reading, and the Peek waits on
    /// its tab while the settings are in front (#1815).
    public static func opensInPeek(fromPeek: Bool) -> Bool { opensInPeek && !fromPeek }

    /// The page for `pageURL`'s origin (scheme and host), nil for a page without a host.
    public static func url(for pageURL: String) -> String? {
        guard let u = URL(string: pageURL), let host = u.host, !host.isEmpty else { return nil }
        let origin = "\(u.scheme ?? "https")://\(host)"
        return "chrome://settings/content/siteDetails?site=" + (origin.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? origin)
    }
}
