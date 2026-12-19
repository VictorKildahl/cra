import Foundation

/// What opening another tab does to the tabs picked with ⌘/⇧-click (#1931). Another tab opened (⌘T's new tab, a link,
/// ⌃Tab) ends them, as in Arc, so its row takes the selection's fill: the sidebar draws the picks instead of the open
/// tab while there are any, and the new tab showed no selection. Opening one of the picks keeps them.
public enum PicksAfterOpen {
    /// Whether `picks` stay now that `open` is the open tab; `openWhenPicked` was the open tab at the last pick.
    public static func stay(picks: Set<UUID>, open: UUID?, openWhenPicked: UUID?) -> Bool {
        guard !picks.isEmpty, let open else { return true }
        return open == openWhenPicked || picks.contains(open)
    }
}
