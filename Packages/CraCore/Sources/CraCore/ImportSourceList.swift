import Foundation

/// What the import window's browser step lists, and which apps its Dock art shows.
public enum ImportSourceList {
    /// The browser step's order (Victor, 7 Dec 2026): Arc, Dia, Zen and Safari, then the biggest browsers, then the
    /// small ones, and the bookmarks file always last.
    public static let order = ["arc", "dia", "zen", "safari", "chrome", "edge", "firefox", "brave", "opera", "operagx",
                               "vivaldi", "chromium", "helium", "yab", "ardia", "phi", "crest"]
    public static let bookmarksFile = "bookmarks-file"

    /// Every browser Cra can import from, in `order` whatever this Mac has: one with nothing to bring
    /// over keeps its place, dimmed, so people see what Cra reads. A browser `order` doesn't know yet
    /// comes after the known ones, and the bookmarks file after everything.
    public static func ordered(_ ids: [String]) -> [String] {
        let known = order.filter(ids.contains)
        let unknown = ids.filter { !order.contains($0) && $0 != bookmarksFile }
        return known + unknown + (ids.contains(bookmarksFile) ? [bookmarksFile] : [])
    }

    /// The two apps beside Cra's tile in the default browser step's Dock art. The left one is
    /// the current default browser, where Cra's tile lands; the right one is Arc, or Dia when Arc
    /// is on the left. Cra itself never stands in for either (it is the default on a Mac that has
    /// run Cra before), nor does the same app appear twice: the next installed browser of
    /// `fallbacks` takes the place.
    public static func dockNeighbours(defaultBrowser: String?, installed: Set<String>, isCra: (String) -> Bool,
                                      fallbacks: [String]) -> (left: String?, right: String?) {
        func usable(_ id: String) -> Bool { installed.contains(id) && !isCra(id) }
        var left = defaultBrowser.flatMap { usable($0) ? $0 : nil }
        let right = fallbacks.first { usable($0) && $0 != left }
        if left == nil { left = fallbacks.first { usable($0) && $0 != right } }
        return (left, right)
    }
}
