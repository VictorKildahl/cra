import CraCore
import Testing

struct SpaceCardReorderTests {
    @Test func theGapFollowsThePointerInBothDirections() {
        let cards = ["A", "B", "C"]
        func preview(_ x: Double) -> [String] {
            SpaceCardReorder.preview(cards, moving: "B", x: x, width: 240, gap: 24)
        }
        #expect(preview(286) == cards)
        #expect(preview(239) == ["B", "A", "C"])
        #expect(preview(552) == ["A", "C", "B"])
        #expect(preview(-100) == preview(239))
        #expect(preview(900) == preview(552))
    }

    @Test func theLeftHandleMustReachTheNextSlotBeforeItsNeighbourMoves() {
        let cards = ["A", "B"]
        #expect(SpaceCardReorder.preview(cards, moving: "A", x: 22 + 210, width: 240, gap: 24) == cards)
        #expect(SpaceCardReorder.preview(cards, moving: "A", x: 22 + 270, width: 240, gap: 24) == ["B", "A"])
        #expect(SpaceCardReorder.preview(cards, moving: "C", x: 0, width: 240, gap: 24) == cards)
    }
}
