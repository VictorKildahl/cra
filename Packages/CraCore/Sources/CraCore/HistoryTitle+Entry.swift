import Foundation

/// Apart from HistoryTitle's rule so Tests/test-browser-manager.sh can compile that rule with BrowserManager without
/// SidebarModel (HistoryEntry).
extension HistoryTitle {
    /// The page's history entry with the title it set; nil when there is nothing to change: no entry
    /// for the page (an address its own script moved to is not a visit), no title, or the same one.
    public static func retitled(_ entry: HistoryEntry?, title: String) -> HistoryEntry? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var e = entry, !title.isEmpty, title != e.url, title != e.title else { return nil }
        e.title = title
        return e
    }
}
