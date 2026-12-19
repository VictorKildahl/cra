import Foundation
import CraCore
import Testing

/// #1944: Arc deletes an empty space without asking.
struct SpaceDeletionTests {
    /// An empty space goes at once; a tab or a folder anywhere in it asks first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1944")) func onlyASpaceWithSomethingInItAsks() {
        #expect(!SpaceDeletion.asksFirst(pinned: 0, today: 0, favorites: 0, sharedFavorites: false))
        #expect(SpaceDeletion.asksFirst(pinned: 1, today: 0, favorites: 0, sharedFavorites: false))
        #expect(SpaceDeletion.asksFirst(pinned: 0, today: 2, favorites: 0, sharedFavorites: false))
        #expect(SpaceDeletion.asksFirst(pinned: 0, today: 0, favorites: 1, sharedFavorites: false))
    }

    /// Favorites every space shares stay when the space goes: they don't make an empty space ask.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1944")) func sharedFavoritesDontCount() {
        #expect(!SpaceDeletion.asksFirst(pinned: 0, today: 0, favorites: 5, sharedFavorites: true))
        #expect(SpaceDeletion.asksFirst(pinned: 0, today: 1, favorites: 5, sharedFavorites: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1943"))
    func theWindowGoesToTheSpaceOnTheLeft() {
        let ids = (0..<3).map { _ in UUID() }
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[2], in: ids) == ids[1])
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[1], in: ids) == ids[0])
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[0], in: ids) == ids[1], "the first space has nothing on its left")
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[0], in: [ids[0]]) == nil)
        #expect(SpaceDeletion.spaceShownAfterDeleting(UUID(), in: ids) == nil)
    }
}
