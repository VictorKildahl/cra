/// How a list redraws when its model changes: in place, keeping every row's view, or rebuilt.
///
/// Library ▸ Downloads rebuilt its whole table on every progress report of a running download, many
/// times a second. Each rebuild took the rows' views out of the window, and with them the hovered row's
/// tip, whose 1.6 s wait started again every time: a running download's speed never showed on hover
/// (#1172). A change that keeps the same rows in the same order only refreshes what they show.
public enum ListRefresh {
    /// Whether `new` can be shown by refreshing the rows already on screen for `old`: the same rows, each
    /// named by a key, in the same order. A row with no key (one whose contents are a group that can
    /// change, such as a grid of media) always rebuilds the list.
    public static func inPlace(old: [String?], new: [String?]) -> Bool {
        guard !new.isEmpty, old.count == new.count else { return false }
        return zip(old, new).allSatisfy { a, b in a != nil && a == b }
    }
}
