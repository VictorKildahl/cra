import CraCore
import Testing

/// GitHub #1488: shared favorites stay still on a jump past the next space.
struct SpaceSettleFavoritesTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1488"))
    func aJumpPastTheNextSpaceHoldsEveryPageItCrosses() {
        #expect(SpaceSettleFavorites.held(from: 0, to: 2, lists: ["a", "a", "a"]) == 0...2)
        #expect(SpaceSettleFavorites.held(from: 3, to: 0, lists: ["a", "a", "a", "a"]) == 0...3)
        #expect(SpaceSettleFavorites.held(from: 0.4, to: 2, lists: ["a", "a", "a"]) == 0...2, "mid-settle, from between pages")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1488"))
    func theNextSpaceAsBefore() {
        #expect(SpaceSettleFavorites.held(from: 0.3, to: 1, lists: ["a", "a"]) == 0...1)
        #expect(SpaceSettleFavorites.held(from: 1.7, to: 1, lists: ["a", "a", "a"]) == 1...2)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1488"))
    func aPageWithOtherFavoritesOnTheWayLetsTheTilesGo() {
        #expect(SpaceSettleFavorites.held(from: 0, to: 2, lists: ["a", "b", "a"]) == nil, "another profile's list between")
        #expect(SpaceSettleFavorites.held(from: 0, to: 1, lists: ["a", "b"]) == nil)
        #expect(SpaceSettleFavorites.held(from: 0, to: 1, lists: [String?.none, nil]) == nil, "no favorites at all")
        #expect(SpaceSettleFavorites.held(from: 1, to: 1, lists: ["a", "a"]) == nil, "no move")
    }
}
