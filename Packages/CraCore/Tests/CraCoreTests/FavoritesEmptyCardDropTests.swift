import CraCore
import Testing

/// Arc's empty Favorites card, closed with its ×, comes back while a tab that the favorites take is dragged over the
/// space's name, so the tab can still become the first favorite.
struct FavoritesEmptyCardDropTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1095")) func aDragOverTheNameBringsTheClosedCardBack() {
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
}
