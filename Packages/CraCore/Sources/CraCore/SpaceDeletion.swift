import Foundation

/// Delete Space (#1944, ikoshura's videos of Arc beside Cra): Arc asks "Delete your “Name” Space?" ("This will archive
/// all the tabs and folders inside it.") only when the space holds something to archive; an empty space goes at once.
/// Cra asked every time.
public enum SpaceDeletion {
    /// Whether Delete Space asks first: anything in the space's Pinned or Today, a folder as much as a tab, or in its
    /// own Favorites. Favorites shared by every space (Settings' shared favorites) stay when the space goes, so they
    /// don't count.
    public static func asksFirst(pinned: Int, today: Int, favorites: Int, sharedFavorites: Bool) -> Bool {
        pinned + today + (sharedFavorites ? 0 : favorites) > 0
    }

    /// The space a window showing `deleted` goes to: the one on its left, as Arc does (#1943), or the one on its right
    /// when it was the first. Nil when `deleted` isn't in `order` or is the only space.
    public static func spaceShownAfterDeleting(_ deleted: UUID, in order: [UUID]) -> UUID? {
        guard let i = order.firstIndex(of: deleted), order.count > 1 else { return nil }
        return order[i > 0 ? i - 1 : 1]
    }
}
