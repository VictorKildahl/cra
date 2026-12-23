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

    /// An empty space Delete Space took, for ⌘Z to put back (#2320, giladgd's recording of Arc: "Space deleted! Use ⌘Z
    /// to undo.", then the same space again, in front).
    public struct Deleted: Equatable, Sendable {
        /// The space as it was saved, with its name, icon, theme and profile.
        public var space: Space
        /// The space's own lists, empty. Shared favorites aren't one: they stayed.
        public var lists: [SidebarItem]
        /// The space that was on its left; nil when it was the first.
        public var left: UUID?
        /// Its place in the order, for when the space on its left is gone too.
        public var index: Int
        public var deletedAt: Date

        public init?(_ space: Space, lists: [SidebarItem], order: [UUID], at deletedAt: Date) {
            guard let index = order.firstIndex(of: space.id) else { return nil }
            self.space = space
            self.lists = lists
            self.left = index > 0 ? order[index - 1] : nil
            self.index = index
            self.deletedAt = deletedAt
        }

        /// Where it goes back in `order`: right of the space it was right of, first when it was the first.
        public func place(in order: [UUID]) -> Int {
            guard let left else { return 0 }
            return order.firstIndex(of: left).map { $0 + 1 } ?? min(index, order.count)
        }
    }
}
