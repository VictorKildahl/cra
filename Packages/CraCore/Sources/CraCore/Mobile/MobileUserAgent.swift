import Foundation

/// What the iPhone app's pages see as the browser. WebKit builds the user agent and ends it with
/// `WKWebViewConfiguration.applicationNameForUserAgent`, "Mobile/15E148" by default: the mark of an
/// app's in-app web view, with no Safari in it. Some sites send such a view off to Safari; x.com
/// redirects it to `x-safari-https://redirect.x.com/…` (#1071), which Cra then offered to open in
/// "another app", Safari. Safari ends "Version/<iOS> Mobile/15E148 Safari/604.1", as other iPhone
/// browsers' user agents do, so the app ends its own the same way.
public enum MobileUserAgent {
    /// Safari's ending for iOS `systemVersion` ("26.1" → "Version/26.1 …"): its major and minor
    /// version, ".0" when there is no minor, 26.0 when the version can't be read.
    public static func applicationName(systemVersion: String) -> String {
        let parts = systemVersion.split(separator: ".").map(String.init)
        let major = parts.first.flatMap { Int($0) } ?? 26
        let minor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        return "Version/\(major).\(minor) Mobile/15E148 Safari/604.1"
    }

    /// A user agent a site takes for Safari rather than an app's web view: Safari's version and
    /// name are both in it.
    public static func readsAsSafari(_ agent: String) -> Bool {
        agent.contains("Version/") && agent.contains(" Safari/")
    }
}
