/// Arc copies a tab dragged with ⌥ held: the copy cursor shows while it moves, the tab stays where it was, a new tab of
/// the same page goes where it's let go, and that copy is the one open (Arc 1.175.0, measured 1 Dec 2026 on an offline
/// copy: ⌥-dragging "Page 2" below "Page 4" in a folder left Page 2 in place and saved a new Page 2 item there, #1067).
/// macOS narrows a drag's operations to copy while ⌥ is down.
public enum SidebarOptionDrop {
    /// Where the drop would put the dragged row.
    public enum Place: Sendable { case slot, folder, split, splitRow }

    /// Whether letting go copies the dragged row instead of moving it: a single tab (picked tabs, folders and splits
    /// move as before, unmeasured in Arc), with the drag allowing a copy and not a move (⌥ held), into a slot of a list
    /// or onto a folder. Combining into a split, or into a split row, moves as before.
    public static func copies(allowsCopy: Bool, allowsMove: Bool, draggedIsTab: Bool, picked: Int, place: Place?) -> Bool {
        guard allowsCopy, !allowsMove, draggedIsTab, picked <= 1, let place else { return false }
        return place == .slot || place == .folder
    }
}
