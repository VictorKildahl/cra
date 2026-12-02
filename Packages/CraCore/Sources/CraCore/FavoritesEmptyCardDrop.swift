/// Arc's empty Favorites card ("Drag to add Favorites", #157) closes for good with its ×, and then a tab dragged to the
/// top of the sidebar brings it back under the pointer: let go there, the tab becomes a favorite, and the card hides
/// again once the drag ends (Arc, screen recording, 2 Dec 2026). The 8 pt drop strip that stands in for the closed card
/// lies in front of the top of the space's name (#1095); a drag that reaches the strip first brings the card back too,
/// so the first favorite lands on Arc's card and not on the strip's own "Add to Favorites".
public enum FavoritesEmptyCardDrop {
    /// Whether the card stands in for the tiles: no favorites yet, not a Blank or incognito window's space (which has no
    /// card), and either never closed or a drag that these favorites take has come over the space's name.
    public static func shows(hasFavorites: Bool, standalone: Bool, closed: Bool, draggedOverName: Bool) -> Bool {
        !hasFavorites && !standalone && (!closed || draggedOverName)
    }

    /// What is dragged over the space's name. The favorites take a tab, and a split as one tile (a pane brings its
    /// split along); a folder or a group never becomes a favorite.
    public enum DraggedRow: Sendable { case tab, split, other }

    /// Whether a drag over the space's name brings the closed card back: only a row that the favorites would take. A
    /// folder or a group dragged to the top of the sidebar raises no card that cannot hold it.
    public static func comesBack(for row: DraggedRow, accepted: Bool) -> Bool {
        accepted && row != .other
    }
}
