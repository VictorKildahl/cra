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

    /// A folder open inside an open folder gets a card on its parent's card, a level further in on the left (a pad
    /// and a row's indent) and a pad on the right. Ending on the same row, the outer card's bottom sits a pad below
    /// the inner one's.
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
        #expect(Cards.frame(of: plan.cards[0], rows: rows, area: area, indent: 16) == CGRect(x: 8, y: -pad, width: 224, height: 3 * 41 + 40 + 3 * pad))
        #expect(Cards.frame(of: plan.cards[1], rows: rows, area: area, indent: 16) == CGRect(x: 8 + pad + 16, y: 82 - pad, width: 224 - 2 * pad - 16, height: 81 + 2 * pad))
    }

    /// Dia 1.58.1 starts a group's card inside another group under its parent's tabs: 16 pt in from the parent's
    /// card, one level of its rows, and 3 pt in on the right (a 2x capture, 3 Dec 2026). So each card here starts
    /// where its parent's rows start their fill, a level (16 pt indent and a 4 pt pad) further in, and ends a pad in,
    /// the rows' own right edge. Before, a nested card was a pad in on both sides and did not look nested.
    @Test func eachNestedCardStartsWhereItsParentsRowsStartTheirFill() {
        // Project (open), Overview, Design (open), Mock, Sketches (open), Draft: three levels of cards
        let depths = [0, 1, 1, 2, 2, 3]
        let plan = Cards.plan(depths: depths, open: [true, false, true, false, true, false])
        let area = CGRect(x: 8, y: 0, width: 312, height: 300)
        let rows = plan.inset.indices.map {
            CGRect(x: area.minX + plan.inset[$0], y: CGFloat($0) * 41, width: area.width - 2 * plan.inset[$0], height: 40)
        }
        let cards = plan.cards.map { Cards.frame(of: $0, rows: rows, area: area, indent: 16) }
        #expect(cards.map(\.minX) == [8, 28, 48])
        #expect(cards.map(\.maxX) == [320, 316, 312])
        // A row's fill starts its depth's indent into the row: Overview's where Design's card starts, Mock's where
        // Sketches' does.
        #expect(cards[1].minX == rows[1].minX + CGFloat(depths[1]) * 16)
        #expect(cards[2].minX == rows[3].minX + CGFloat(depths[3]) * 16)
    }

    /// Two open folders one after the other are two cards with room between them. Before, each card's pads sat inside
    /// its own edge, so the first card's bottom and the second's top were the rows' 1 pt spacing apart and the cards
    /// touched (ycombinator.com over GitHub in Today, 7 Dec 2026).
    @Test func openFoldersNextToEachOtherHaveRoomBetweenTheirCards() {
        // ycombinator.com (open), 4 tabs, GitHub (open), 3 tabs
        let depths = [0, 1, 1, 1, 1, 0, 1, 1, 1]
        let plan = Cards.plan(depths: depths, open: depths.indices.map { $0 == 0 || $0 == 5 })
        #expect(plan.cards == [Cards.Card(first: 0, last: 4, level: 0, bottomPads: 1),
                               Cards.Card(first: 5, last: 8, level: 0, bottomPads: 1)])
        #expect(plan.below[4] == pad + Cards.between)
        #expect(plan.below[8] == pad)

        // Laid out as SpaceListView does: 1 pt between rows, then the plan's room above and below each.
        let area = CGRect(x: 8, y: 0, width: 224, height: 500)
        var y: CGFloat = 0
        let rows = depths.indices.map { i -> CGRect in
            y += 1 + plan.above[i]
            defer { y += 40 + plan.below[i] }
            return CGRect(x: area.minX + plan.inset[i], y: y, width: area.width - 2 * plan.inset[i], height: 40)
        }
        let cards = plan.cards.map { Cards.frame(of: $0, rows: rows, area: area, indent: 16) }
        #expect(cards[1].minY - cards[0].maxY == 1 + Cards.between)
        // Dia 1.60.1's tab group cards are 6 pt apart (12 px at 2x, tonibiocic's measure in Discussion #1511).
        #expect(cards[1].minY - cards[0].maxY == 6)
    }

    /// The same between folders open side by side on a card: Design's and Research's cards on Project's don't touch.
    /// A card that starts right after its parent's header, or a plain row after a card, gets no more room than before.
    @Test func openFoldersNextToEachOtherOnACardHaveRoomBetweenTheirCards() {
        // Project (open), Design (open), Mock, Research (open), Notes, then a top-level tab
        let plan = Cards.plan(depths: [0, 1, 2, 1, 2, 0], open: [true, true, false, true, false, false])
        #expect(plan.cards.map(\.level) == [0, 1, 1])
        #expect(plan.below == [0, 0, pad + Cards.between, 0, 2 * pad, 0])
        #expect(plan.above == [pad, pad, 0, pad, 0, 0])

        let after = Cards.plan(depths: [0, 1, 0], open: [true, false, false])
        #expect(after.below == [0, pad, 0])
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

    /// Dia 1.60, the reporter's captures on GitHub #2055: a closed folder with a loaded tab in sight lies on a card with
    /// it, a closed one with none is a plain row; a subfolder with no color of its own is a plain row on its parent's
    /// card, and gets a card of its own only with a color other than that card's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2055")) func diaOpensACardOnlyWhereItsGroupsShowOne() {
        typealias F = SidebarFolderCards.Folder
        // Folder 1 (red, closed, its loaded tab under it), Folder 2 (amber, closed, nothing loaded), a tab, Folder 3 (open).
        #expect(SidebarFolderCards.opens(depths: [0, 1, 0, 0, 0, 1],
                                         folders: [F(expanded: false, color: .red), nil, F(expanded: false, color: .amber), nil,
                                                   F(expanded: true, color: nil), nil])
                == [true, false, false, false, true, false])
        // Folder 1 open (red) > Nested 1 (none) > tab, Nested 2 (none) > Nested 3 (none) > tab; then a tab on Folder 1.
        let nested: [Int?] = [0, 1, 2, 1, 2, 3, 1]
        let plain: [F?] = [F(expanded: true, color: .red), F(expanded: true, color: nil), nil, F(expanded: true, color: nil),
                           F(expanded: true, color: nil), nil, nil]
        #expect(SidebarFolderCards.opens(depths: nested, folders: plain) == [true, false, false, false, false, false, false])
        var colored = plain
        colored[3] = F(expanded: true, color: .blue)
        colored[4] = F(expanded: true, color: .red)
        #expect(SidebarFolderCards.opens(depths: nested, folders: colored) == [true, false, false, true, true, false, false],
                "Nested 2 is blue on a red card, and Nested 3's red is not Nested 2's blue")
        colored[3] = F(expanded: true, color: .red)
        #expect(SidebarFolderCards.opens(depths: nested, folders: colored) == [true, false, false, false, false, false, false],
                "the same color as the card it is on")
        // A divider ends every card: a closed folder above it with nothing under it opens none.
        #expect(SidebarFolderCards.opens(depths: [0, nil, 0], folders: [F(expanded: false, color: .red), nil, nil]) == [false, false, false])
    }
}
