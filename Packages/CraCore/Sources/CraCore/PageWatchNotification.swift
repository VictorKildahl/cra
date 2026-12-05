import Foundation

/// The system notification Notify Me posts when a watched page matched: the page's name as the title, what changed as
/// the body (`PageWatchAnswer`: the page's own line, the amounts compared, or for any change the model's sentence).
public enum PageWatchNotification {
    public struct Content: Equatable, Sendable {
        public let title: String
        public let body: String

        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    public static let maximumTitleLength = 80

    public static func content(for watch: PageWatch, answer: PageWatchAnswer) -> Content {
        Content(title: TidyTabs.clip(title(for: watch), maximumTitleLength), body: answer.cleaned().summary)
    }

    /// The page's title, or its host as the address bar shows it when the title is empty or only the address (a page
    /// watched before its title came in).
    static func title(for watch: PageWatch) -> String {
        let t = watch.title
        if !t.isEmpty, t != watch.url, !t.hasPrefix("http://"), !t.hasPrefix("https://") { return t }
        guard var host = URL(string: watch.url)?.host()?.lowercased(), !host.isEmpty else { return watch.url }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return IDNDisplay.host(host)
    }
}
