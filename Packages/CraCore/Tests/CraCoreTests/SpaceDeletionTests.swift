import Foundation
import CraCore
import Testing

/// #1944: Arc deletes an empty space without asking.
struct SpaceDeletionTests {
    /// An empty space goes at once; a tab or a folder anywhere in it asks first.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1944")) func onlyASpaceWithSomethingInItAsks() {
        #expect(!SpaceDeletion.asksFirst(pinned: 0, today: 0, favorites: 0, sharedFavorites: false))
        #expect(SpaceDeletion.asksFirst(pinned: 1, today: 0, favorites: 0, sharedFavorites: false))
        #expect(SpaceDeletion.asksFirst(pinned: 0, today: 2, favorites: 0, sharedFavorites: false))
        #expect(SpaceDeletion.asksFirst(pinned: 0, today: 0, favorites: 1, sharedFavorites: false))
    }

    /// Favorites every space shares stay when the space goes: they don't make an empty space ask.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1944")) func sharedFavoritesDontCount() {
        #expect(!SpaceDeletion.asksFirst(pinned: 0, today: 0, favorites: 5, sharedFavorites: true))
        #expect(SpaceDeletion.asksFirst(pinned: 0, today: 1, favorites: 5, sharedFavorites: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1943"))
    func theWindowGoesToTheSpaceOnTheLeft() {
        let ids = (0..<3).map { _ in UUID() }
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[2], in: ids) == ids[1])
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[1], in: ids) == ids[0])
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[0], in: ids) == ids[1], "the first space has nothing on its left")
        #expect(SpaceDeletion.spaceShownAfterDeleting(ids[0], in: [ids[0]]) == nil)
        #expect(SpaceDeletion.spaceShownAfterDeleting(UUID(), in: ids) == nil)
    }

    private func deleted(_ i: Int, from order: [UUID]) -> SpaceDeletion.Deleted? {
        let space = Space(id: order[i], title: "Studio", emoji: "⭐️", theme: SpaceTheme.presets[0], favoritesContainerID: UUID(),
                          pinnedContainerID: UUID(), todayContainerID: UUID(), createdAt: Date(timeIntervalSince1970: 0))
        return SpaceDeletion.Deleted(space, lists: [], order: order, at: Date(timeIntervalSince1970: 1))
    }

    /// ⌘Z puts an empty space back where it was, whatever moved or went since.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320")) func undoPutsTheSpaceBackInItsPlace() throws {
        let ids = (0..<4).map { _ in UUID() }
        let first = try #require(deleted(0, from: ids)), third = try #require(deleted(2, from: ids))
        #expect(first.place(in: [ids[1], ids[2], ids[3]]) == 0)
        #expect(third.place(in: [ids[0], ids[1], ids[3]]) == 2)
        #expect(third.place(in: [ids[1], ids[3], ids[0]]) == 1, "right of the space it was right of, moved since")
        #expect(third.place(in: [ids[0], ids[3], UUID()]) == 2, "that space is gone: its old place")
        #expect(third.place(in: [ids[0]]) == 1, "never past the end")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320")) func aSpaceNotInTheListHasNothingToUndo() {
        let id = UUID()
        let space = Space(id: id, title: "", emoji: "", theme: SpaceTheme.presets[0], favoritesContainerID: UUID(),
                          pinnedContainerID: UUID(), todayContainerID: UUID(), createdAt: Date(timeIntervalSince1970: 0))
        #expect(SpaceDeletion.Deleted(space, lists: [], order: [UUID()], at: Date(timeIntervalSince1970: 1)) == nil)
    }
}
