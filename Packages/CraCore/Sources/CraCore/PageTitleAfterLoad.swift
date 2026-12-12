import Foundation

/// A page that loaded without telling its title (#1560). Chromium reports a title only when a page sets one that
/// differs from the last it reported, so a page without a `<title>` said nothing and the tab kept the title of the page
/// before it: a pinned tab away from its page showed its pinned page's name. Once such a page has loaded, its own
/// `document.title` decides.
public enum PageTitleAfterLoad {
    /// Whether to read the page's title at the end of its load: nothing named this document while it loaded.
    public static func asks(titleSinceDocumentStarted: Bool, errorPage: Bool) -> Bool {
        !titleSinceDocumentStarted && !errorPage
    }

    /// The tab's title from the page's own `document.title` (nil when it couldn't be read): empty for a page without
    /// one, so the row falls back to its address; nil when it is the title the tab already has.
    public static func title(document: String?, saved: String) -> String? {
        guard let document else { return nil }
        let trimmed = document.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == saved ? nil : trimmed
    }
}
