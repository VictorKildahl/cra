import CoreGraphics
import CraCore
import Testing

/// Folder cards (GitHub #971): which rows sit on which card, how far in, and the room around each card.
struct SidebarFolderCardsTests {
    typealias Cards = SidebarFolderCards
    let pad = SidebarFolderCards.pad

    /// An open folder's card holds its header and its tabs, and ends at the next row at its own depth.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/971"))
    func anOpenFolderAndItsTabsAreOneCard() {
        // tab, Folder (open), tab, tab, tab
        let plan = Cards.plan(depths: [0, 0, 1, 1, 0], open: [false, true, false, false, false])
        #expect(plan.cards == [Cards.Card(first: 1, last: 3, level: 0, bottomPads: 1)])
        #expect(plan.inset == [0, pad, pad, pad, 0])
        #expect(plan.above == [0, pad, 0, 0, 0])
        #expect(plan.below == [0, 0, 0, pad, 0])
    }

    /// A folder open inside an open folder gets a card on its parent's card, a pad further in. Ending on the same
    /// row, the outer card's bottom sits a pad below the inner one's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/971"))
    func aFolderInsideAnotherIsACardOnItsCard() {
        // Project (open), tab, Design (open), tab, then a top-level tab
        let plan = Cards.plan(depths: [0, 1, 1, 2, 0], open: [true, false, true, false, false])
        #expect(plan.cards == [Cards.Card(first: 0, last: 3, level: 0, bottomPads: 2),
                               Cards.Card(first: 2, last: 3, level: 1, bottomPads: 1)])
        #expect(plan.inset == [pad, pad, 2 * pad, 2 * pad, 0])
        #expect(plan.below[3] == 2 * pad)
        #expect(plan.cards[1].cornerRadius == SidebarFolderCards.radius - pad)

        let rows = (0..<5).map { CGRect(x: 8, y: CGFloat($0) * 41, width: 224, height: 40) }
        let area = CGRect(x: 8, y: 0, width: 224, height: 205)
        #expect(Cards.frame(of: plan.cards[0], rows: rows, area: area) == CGRect(x: 8, y: -pad, width: 224, height: 3 * 41 + 40 + 3 * pad))
        #expect(Cards.frame(of: plan.cards[1], rows: rows, area: area) == CGRect(x: 8 + pad, y: 82 - pad, width: 224 - 2 * pad, height: 81 + 2 * pad))
    }

    /// A closed folder opens no card, even with its open tab peeking under it; an open one with nothing in it is a
    /// card around its header alone.
    @Test func closedFoldersAndEmptyOpenOnes() {
        let peek = Cards.plan(depths: [0, 1, 0], open: [false, false, false])
        #expect(peek.cards.isEmpty && peek.inset == [0, 0, 0])
        let empty = Cards.plan(depths: [0, 0], open: [true, false])
        #expect(empty.cards == [Cards.Card(first: 0, last: 0, level: 0, bottomPads: 1)])
        #expect(empty.below == [pad, 0])
    }

    /// A row that belongs to no folder (the divider between pinned and Today) ends every card, and the last row of the
    /// list ends what is still open.
    @Test func theDividerAndTheEndCloseCards() {
        let plan = Cards.plan(depths: [0, 1, nil, 0, 1], open: [true, false, false, true, false])
        #expect(plan.cards == [Cards.Card(first: 0, last: 1, level: 0, bottomPads: 1),
                               Cards.Card(first: 3, last: 4, level: 0, bottomPads: 1)])
        #expect(plan.inset == [pad, pad, 0, pad, pad])
        #expect(plan.below == [0, pad, 0, 0, pad])
    }
}
