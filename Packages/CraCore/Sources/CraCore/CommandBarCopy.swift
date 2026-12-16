import Foundation

/// ⇧⌘C with the command bar open (#1758). Arc copies the address in the bar, not the page behind it: "you" completed
/// to youtube.com puts https://youtube.com/ on the clipboard with "Copied Current URL" (the reporter's video of Arc).
/// Cra copied the page behind the bar.
public enum CommandBarCopy {
    /// What ⇧⌘C copies from the bar: `page`, the address Return would open from the selected row (⌘Return's), without
    /// trackers and with a bare host's "/" as Chromium writes it. nil leaves ⇧⌘C to the page behind the bar: nothing
    /// typed (⌘T's tab list), or a row that opens no page (a command, a space).
    public static func address(query: String, page: String?) -> String? {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty, let page, !page.isEmpty else { return nil }
        let clean = CleanURL.withoutTrackers(page)
        guard var parts = URLComponents(string: clean), ["http", "https"].contains(parts.scheme?.lowercased()),
              parts.host?.isEmpty == false, parts.path.isEmpty else { return clean }
        parts.path = "/"
        return parts.string ?? clean
    }
}
