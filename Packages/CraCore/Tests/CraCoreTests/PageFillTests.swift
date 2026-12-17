import CoreGraphics
import CraCore
import Testing

/// Before a page paints, its card shows the page's colour. Under the toolbar that fill was 1 pt narrower than the
/// toolbar on both sides, all the way down, so the sidebar showed through a 1 pt strip until a reload painted the page.
struct PageFillTests {
    /// A card with Arc's 10 pt round, its page under the toolbar (AppKit's y goes up: the toolbar is above maxY).
    let page = CGRect(x: 0, y: 0, width: 800, height: 600)

    @Test func underTheToolbarTheFillMeetsBothEdgesOfTheCard() throws {
        let fill = PageFill.frames(page: page, cornerRadius: 10, toolbar: true)
        let sides = try #require(fill.sides)
        // From the top of the bottom corners up to the toolbar, edge to edge like the toolbar above it.
        #expect(sides == CGRect(x: 0, y: 10, width: 800, height: 590))
        #expect(sides.maxY == page.maxY)
    }

    @Test func theRoundedCornersStayInsideTheCard() {
        // The page window's anti-aliased corners would show a fill reaching the card's curve as a light rim.
        let fill = PageFill.frames(page: page, cornerRadius: 10, toolbar: true)
        #expect(fill.round == CGRect(x: 1, y: 1, width: 798, height: 599))
    }

    @Test func withoutAToolbarTheTopCornersAreRoundToo() throws {
        let fill = PageFill.frames(page: page, cornerRadius: 10, toolbar: false)
        #expect(fill.round == CGRect(x: 1, y: 1, width: 798, height: 598))
        #expect(try #require(fill.sides) == CGRect(x: 0, y: 10, width: 800, height: 580))
    }

    @Test func aSquareCardIsFilledEdgeToEdge() {
        let fill = PageFill.frames(page: page, cornerRadius: 0, toolbar: true)
        #expect(fill.round == page)
        #expect(fill.sides == nil)
    }

    @Test func aPageShorterThanItsCornersHasNoSides() {
        let short = CGRect(x: 0, y: 0, width: 800, height: 15)
        #expect(PageFill.frames(page: short, cornerRadius: 10, toolbar: false).sides == nil)
    }
}
