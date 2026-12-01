/// The window commands a Peek hands to its browser window rather than keeping them off it, as a Little Window does
/// (it has no sidebar of its own). Arc's Peek is a card in the browser window: ⌃Tab with one open over a pinned tab
/// switches to the recent tab and parks the Peek, which comes back with its tab (Arc 1.174.3, offline copy, real keys,
/// 30 Nov 2026). Cra's Peek swallowed ⌃Tab and nothing happened (#1026). Other sidebar commands weren't measured with a
/// Peek open and stay as they were.
public enum PeekBrowserWindowActions {
    public static let recentTabSwitcher: Set<String> = ["recentTab", "recentTabBackward", "recentTabAllSpaces", "recentTabAllSpacesBackward"]

    public static func goesToBrowserWindow(_ id: String, isPeek: Bool) -> Bool {
        isPeek && recentTabSwitcher.contains(id)
    }
}
