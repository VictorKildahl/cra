import CoreGraphics
import CraCore
import Testing

/// #1926 (adam-fox on the iPhone Duo, public TestFlight 3954): the new tab sheet's suggestions ran under the closed
/// Duo's status column, and the tab switcher's cards kept a phone's tall shape on the open Duo's landscape page.
struct MobileDuoSheetAndCardsTests {
    /// The suggestion rows keep to the left of the closed Duo's column, as the field above them does; on an iPhone they
    /// span the sheet.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1926"))
    func theSuggestionsKeepClearOfTheStatusColumn() {
        let closed = CGSize(width: 466, height: 678)
        let sides = MobileSideInsets.applied(size: closed, safeLeft: 0, safeRight: 84)
        let list = MobileSearchSheet.listFrame(width: closed.width, top: 100, rows: 4, sideInsets: sides)
        #expect(list == CGRect(x: 0, y: 100, width: 382, height: 4 * MobileSearchSheet.rowHeight))
        #expect(list.maxX <= closed.width - 84)
        let left = MobileSearchSheet.listFrame(width: closed.width, top: 100, rows: 4, sideInsets: (84, 0))
        #expect(left.minX == 84 && left.maxX == closed.width)
        let iPhone = MobileSearchSheet.listFrame(width: 393, top: 100, rows: 4, sideInsets: (0, 0))
        #expect(iPhone == CGRect(x: 0, y: 100, width: 393, height: 4 * MobileSearchSheet.rowHeight))
    }

    /// On a wide screen (the open Duo) a card is as wide as on the widest iPhone (#866) and has the page's shape, on its
    /// side or upright, so it looks like the page it stands for. Phones keep Arc Search's measured card.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1926"))
    func aCardOnTheOpenDuoHasThePagesShape() {
        let landscape = CGSize(width: 951, height: 669), page = CGSize(width: 882, height: 669)
        let insets = MobileScreenClass.wide.carouselInsets(size: landscape, insets: (0, 0))
        let card = MobileTabCarousel.placement(relative: 0, in: landscape, sideInsets: insets, page: page).frame
        #expect(card.width == (440 * MobileTabCarousel.cardScale).rounded())
        #expect(abs(card.width / card.height - page.width / page.height) < 0.01)
        #expect(abs(card.midY - landscape.height * 0.5147) < 0.5, "centred where the row's cards are")

        let upright = CGSize(width: 669, height: 951), tall = CGSize(width: 600, height: 951)
        let uprightInsets = MobileScreenClass.wide.carouselInsets(size: upright, insets: (0, 0))
        let uprightCard = MobileTabCarousel.placement(relative: 0, in: upright, sideInsets: uprightInsets, page: tall).frame
        #expect(abs(uprightCard.width / uprightCard.height - tall.width / tall.height) < 0.01)

        // Every card in the row has the same shape.
        let next = MobileTabCarousel.placement(relative: 1, in: landscape, sideInsets: insets, page: page).frame
        #expect(next.size == card.size)
        // Without a page shape (phones), Arc Search's measured card: 273 × 555 on a 393 × 852 iPhone.
        let phone = MobileTabCarousel.placement(relative: 0, in: CGSize(width: 393, height: 852)).frame
        #expect(phone.size == CGSize(width: 273, height: 555))
    }
}
