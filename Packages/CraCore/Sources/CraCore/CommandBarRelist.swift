/// The ⌘T bar's rows when an answer comes in after they are listed: the search engine's suggestions and the
/// profile's Chromium history arrive a moment after each keystroke, and the bar lists again.
///
/// Typed "herbaty", the user saw "herbaty czas" (the previous keystroke's suggestions hold the bar while the new
/// ones load), pressed ↓ towards it, and the new answer listed rows without it: the selection went back to the top
/// row and the row they were heading for was gone (reported 30 Nov 2026). Once the arrows have moved the selection
/// for what is typed, the rows listed stay as they are, where they are, and the selection with them: a late answer
/// changes nothing, as Chrome's omnibox (OmniboxEditModel::OnUpOrDownPressed stops the query "so the matches don't
/// change on the user") and Firefox's address bar (UrlbarView.selectBy, "Freeze results as the user is interacting
/// with them") do. Only a row that went away (its tab closed, its page deleted from history) leaves; if it was the
/// selected one, the row that takes its place is. The next keystroke lists afresh.
/// Before the arrows move, the new answer is listed as it is, and the selection stays on its row if that is still
/// there (a row the pointer selected), as before.
public enum CommandBarRelist {
    /// The row ids to list and the selected index, given the rows listed now (`shown`, `selected` among them), the
    /// rows the new answer lists (`fresh`), whether the arrows moved the selection since the text last changed
    /// (`arrowed`), and which listed rows went away (`gone`).
    public static func rows(shown: [String], selected: Int, fresh: [String], arrowed: Bool,
                            gone: (String) -> Bool = { _ in false }) -> (ids: [String], selected: Int) {
        guard arrowed else {
            let id = shown.indices.contains(selected) ? shown[selected] : nil
            return (fresh, fresh.firstIndex { $0 == id } ?? 0)
        }
        let kept = shown.filter { !gone($0) }
        guard shown.indices.contains(selected) else { return (kept, 0) }
        if let i = kept.firstIndex(of: shown[selected]) { return (kept, i) }
        // The selected row went away: the one below takes its place, or the last row when it was the last.
        let above = shown.prefix(selected).filter { !gone($0) }.count
        return (kept, max(0, min(above, kept.count - 1)))
    }

    /// The inline completion the held list keeps once rows left it (`ids`): the completion belongs to the row that
    /// supplies it (the list's first, what was typed below it), and goes with that row. Deleting that row while the
    /// arrows held the list left its completion behind: the field offered the deleted address again, and Return on
    /// the typed row opened it (Greptile on #1028). Listed afresh, as a delete before the arrows move does, the
    /// completion is worked out again without the page; held, the rows don't move, so no other row comes up to
    /// supply one, and Return runs what was typed.
    public static func completion(_ completion: String?, from row: String?, listed ids: [String]) -> String? {
        guard let completion, let row, ids.contains(row) else { return nil }
        return completion
    }
}
