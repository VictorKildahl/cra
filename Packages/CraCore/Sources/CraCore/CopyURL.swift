import Foundation

/// What Copy URL (⇧⌘C, Arc's "Copy the current tab's URL without trackers") copies (#1758).
public enum CopyURL {
    public enum Source: Equatable, Sendable {
        /// The address of the page the command bar's selected row would open; the bar closes, as Arc's does.
        case commandBarRow(String)
        /// The current tab's address, or every picked tab's (#322).
        case tabs
    }

    /// Arc 1.17x (DuroCodes' recording in #1758): with the command bar open, ⇧⌘C copies the page its selected row would
    /// open ("you" completed to youtube.com copied https://youtube.com/, not the tab's address), shows "Copied Current
    /// URL" and closes the bar. A row that isn't a page (a search, a command, a space) leaves ⇧⌘C to the tab, with the
    /// bar staying open, as before (#1428).
    public static func source(commandBarOpen: Bool, rowURL: String?, rowIsPage: Bool) -> Source {
        guard commandBarOpen, rowIsPage, let url = rowURL, !url.isEmpty else { return .tabs }
        return .commandBarRow(url)
    }

    public static func webAddress(_ text: String) -> URL? {
        guard !text.contains(where: \.isNewline), let url = SerializedURL.parse(text),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}
