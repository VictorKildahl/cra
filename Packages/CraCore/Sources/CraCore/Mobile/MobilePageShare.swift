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
}
