import Foundation

/// A sidebar tab's tooltip, as Arc's TabCellState makes it (giladgd, #944).
public enum TabTooltip {
    /// Arc keeps one rename-hint tab per window (WindowData.renameHintItemID, not saved): the first tab not renamed whose
    /// tooltip shows becomes it, and its tooltip carries "Double-click to rename" on every hover; no other tab's does.
    /// A tab renamed since loses it. Cra showed the hint once ever, then never again (a saved `didShowRenameHint`).
    /// Returns whether this tooltip carries the hint, and the window's hint tab after it.
    public static func renameHint(for item: UUID, renamed: Bool, windowHintItem: UUID?) -> (shows: Bool, hintItem: UUID?) {
        if renamed { return (false, windowHintItem == item ? nil : windowHintItem) }
        if windowHintItem == nil || windowHintItem == item { return (true, item) }
        return (false, windowHintItem)
    }

    public static let renameHintText = L10n.tr("Double-click to rename")

    /// How long the pointer rests on a tab before its tooltip shows, every time: 1.53 s twice in Victor's Arc 1.174 (30 Nov
    /// 2026, 120 fps capture), with no tip at all on the next tab within 3 s of the last one going, where Arc's buttons
    /// show the next tip at once (#944).
    public static let delay: TimeInterval = 1.5
}
