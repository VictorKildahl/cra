import CoreGraphics
import CraCore
import Testing

/// Arc's empty Favorites card, closed with its ×, comes back while a tab that the favorites take is dragged over the
/// space's name, so the tab can still become the first favorite.
struct FavoritesEmptyCardDropTests {
    @Test func dashesCloseEvenlyAtDifferentSidebarWidths() {
        for width in [164.0, 249.5, 297, 327, 450] {
            let pattern = FavoritesEmptyCardDrop.borderPattern(width: width, height: 92.5, radius: 11.5)
            let perimeter = 2 * (width + 92.5 - 4 * 11.5) + 2 * Double.pi * 11.5
            let count = perimeter / pattern.reduce(0, +)
            #expect(abs(count - count.rounded()) < 0.000001)
            #expect(abs(pattern[0] - 5.5) < 0.1 && abs(pattern[1] - 4.5) < 0.1)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1095")) func aDragOverTheNameBringsTheClosedCardBack() {
        // Closed with its ×: hidden at rest.
        #expect(!FavoritesEmptyCardDrop.shows(hasFavorites: false, standalone: false, closed: true, draggedOverName: false))
        // Cra kept it hidden under a drag too, and the name refused the drop: there was nowhere to add a favorite.
        #expect(FavoritesEmptyCardDrop.shows(hasFavorites: false, standalone: false, closed: true, draggedOverName: true),
                "a closed Favorites card comes back while a tab is dragged over the space's name")
        // Never closed: it shows with or without a drag, as before.
        #expect(FavoritesEmptyCardDrop.shows(hasFavorites: false, standalone: false, closed: false, draggedOverName: false))
        #expect(FavoritesEmptyCardDrop.shows(hasFavorites: false, standalone: false, closed: false, draggedOverName: true))
    }

    /// With favorites the strip under the tiles takes the drag, and a Blank or incognito window's space has no card.
    @Test func noCardOverFavoritesOrInABlankOrIncognitoWindow() {
        for closed in [false, true] {
            for dragged in [false, true] {
                #expect(!FavoritesEmptyCardDrop.shows(hasFavorites: true, standalone: false, closed: closed, draggedOverName: dragged))
                #expect(!FavoritesEmptyCardDrop.shows(hasFavorites: false, standalone: true, closed: closed, draggedOverName: dragged))
            }
        }
    }

    /// A folder or a group never becomes a favorite, so dragging one over the name leaves the closed card closed.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1095")) func onlyATabOrASplitBringsTheClosedCardBack() {
        #expect(FavoritesEmptyCardDrop.comesBack(for: .tab, accepted: true))
        #expect(FavoritesEmptyCardDrop.comesBack(for: .split, accepted: true))
        #expect(!FavoritesEmptyCardDrop.comesBack(for: .other, accepted: true),
                "a folder or a group dragged over the space's name does not bring the closed Favorites card back")
        for row in [FavoritesEmptyCardDrop.DraggedRow.tab, .split, .other] {
            #expect(!FavoritesEmptyCardDrop.comesBack(for: row, accepted: false))
        }
    }

    /// Arc's card under a drag, the pointer elsewhere: the dashed line stays, its × goes, and the fill's edge takes the
    /// space's colour. Cra kept the × and drew the card as at rest.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1095")) func aDragHidesTheCloseAndTintsTheCardsEdge() {
        let rest = FavoritesEmptyCardDrop.Look(dragging: false, over: false)
        #expect(rest == .rest)
        #expect(rest.dashedLine && rest.showsClose && !rest.tintedEdge && !rest.dimmed)
        #expect(rest.dragImage == .row)
        let drag = FavoritesEmptyCardDrop.Look(dragging: true, over: false)
        #expect(drag == .drag)
        #expect(!drag.showsClose, "the Favorites card shows no × while a tab is dragged")
        #expect(drag.tintedEdge, "the Favorites card's edge takes the space's colour while a tab is dragged")
        #expect(drag.dashedLine && !drag.dimmed)
        #expect(drag.dragImage == .row, "away from the card the dragged row stays the row")
    }

    /// Arc with the pointer over the card: the line turns solid, the inside dims, and the row that follows the pointer
    /// becomes a favorite tile with the site's icon. Cra kept the full row there. A drag from another window that
    /// reaches the card without passing the name is over it all the same.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1095")) func overTheCardTheLineTurnsSolidAndTheRowBecomesATile() {
        for dragging in [false, true] {
            let over = FavoritesEmptyCardDrop.Look(dragging: dragging, over: true)
            #expect(over == .over)
            #expect(!over.dashedLine && over.dimmed && over.tintedEdge && !over.showsClose)
            #expect(over.dragImage == .tile, "over the Favorites card the dragged row becomes a tile with the site's icon")
        }
    }

    /// Two lines at Arc's 150 pt stay there; a third line takes the card's whole width.
    @Test(arguments: [(224, 240, 150), (224, 300, 150), (224, 301, 204), (224, 420, 204), (140, 200, 120), (10, 200, 0)] as [(CGFloat, CGFloat, CGFloat)])
    func subtitleTakesTheCardOnlyForAThirdLine(card: CGFloat, text: CGFloat, width: CGFloat) {
        #expect(FavoritesEmptyCardDrop.subtitleWidth(card: card) { Int((text / max(1, $0)).rounded(.up)) } == width)
    }
}
