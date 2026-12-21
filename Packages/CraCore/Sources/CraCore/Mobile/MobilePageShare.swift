import Foundation

/// What the page's share sheet hands iOS. Arc Search's offers Add to Home Screen for the page shared, as Safari's does;
/// iOS offers it to a browser with the web-browser entitlement when the page's own web view is among the items shared,
/// for an http or https page (WKWebView's documentation). Cra's shared only the address (GitHub #1307).
public enum MobilePageShare {
    /// Whether the page goes into its share sheet beside its address, so iOS offers Add to Home Screen for it.
    public static func offersHomeScreen(_ address: String?) -> Bool {
        guard let address, let scheme = URLComponents(string: address)?.scheme?.lowercased(),
              URLComponents(string: address)?.host?.isEmpty == false else { return false }
        return scheme == "https" || scheme == "http"
    }

    /// The activity type of iOS's own Open in Safari, Safari's action extension. It opens the plain address, which iOS
    /// gives to the default browser: Cra itself when Cra is the default, so the page came back as a Cra tab (#2246).
    /// Cra's share sheets leave it out wherever their own can stand in (`safariAddress`).
    public static let systemOpenInSafari = "com.apple.mobilesafari.SafariActionExtension"

    /// What Cra's Open in Safari opens for `address`: Safari's x-safari-https address, which opens Safari whatever the
    /// default browser is, for an https page. Nil for anything else, http included: Safari registers no x-safari-http,
    /// so an http page keeps iOS's own action.
    public static func safariAddress(_ address: String) -> String? {
        guard var parts = URLComponents(string: address), parts.scheme?.lowercased() == "https",
              parts.host?.isEmpty == false else { return nil }
        parts.scheme = "x-safari-https"
        return parts.string
    }
}
