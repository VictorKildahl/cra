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

    /// The notice that `watch` keeps failing, or nil unless the check just recorded was the one that made it
    /// `failuresBeforeTelling` in a row: said once per run of failures, never for a page down for a moment, with why,
    /// so a watch that was signed out doesn't stay silent for weeks while the person waits for it.
    public static func broken(for watch: PageWatch) -> Content? {
        guard watch.failures == PageWatch.failuresBeforeTelling, let event = watch.lastEvent, event.outcome == .failed else { return nil }
        return Content(title: TidyTabs.clip(title(for: watch), maximumTitleLength), body: brokenBody(event.reason))
    }

    static func brokenBody(_ reason: PageWatchFailure?) -> String {
        switch reason {
        case .load, nil: L10n.tr("Cra can't load this page any more, so it isn't being watched. Open it to see why.")
        case .signIn: L10n.tr("This page now asks to sign in. Open it and sign in so Cra can keep watching it.")
        case .errorStatus: L10n.tr("This page keeps answering with an error, so it isn't being watched. Open it to see why.")
        case .notAllowed: L10n.tr("This page now leads somewhere Cra doesn't watch.")
        case .model: L10n.tr("This page changed, but Cra couldn't tell whether it's what you asked for. Open it to see.")
        case .timeout: L10n.tr("Checking this page keeps taking too long, so it isn't being watched.")
        }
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
