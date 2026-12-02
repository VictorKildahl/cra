/// Arc's empty Favorites card ("Drag to add Favorites", #157) closes for good with its ×, and then a tab dragged to the
/// top of the sidebar brings it back under the pointer: let go there, the tab becomes a favorite, and the card hides
/// again once the drag ends (Arc, screen recording, 2 Dec 2026). Without that, a space whose card was closed had nowhere
/// to take a first favorite: the drop strip that stands in for the card sits under the space's name, which refuses the
/// drag.
public enum FavoritesEmptyCardDrop {
    /// Whether the card stands in for the tiles: no favorites yet, not a Blank or incognito window's space (which has no
    /// card), and either never closed or a drag that these favorites take has come over the space's name.
    public static func shows(hasFavorites: Bool, standalone: Bool, closed: Bool, draggedOverName: Bool) -> Bool {
        !hasFavorites && !standalone && (!closed || draggedOverName)
    }
}
