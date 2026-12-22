import CoreGraphics
import CraCore
import Testing

/// What Cra copies of a page's picture for its toolbar's colour and the switcher's thumbnail (GitHub #2230).
@Suite(.bug("https://github.com/crabrowser/cra/issues/2230"))
struct PagePictureTests {
    let limit = CGSize(width: 316, height: 210)

    /// The same patch the full screenshot was cropped to, so the bar's colour doesn't change.
    @Test(arguments: [0.0, 15.0]) func theCornerIsTheScreenshotsPatch(scrollbar: Double) throws {
        let copy = try #require(PagePicture.toolbarCorner(page: CGSize(width: 1280, height: 800), scrollbarWidth: scrollbar))
        let patch = try #require(ToolbarSample.patch(imageWidth: 2560, imageHeight: 1600, scale: 2, scrollbarWidth: scrollbar))
        #expect(copy.rect == CGRect(x: patch.x / 2, y: patch.y / 2, width: patch.width / 2, height: patch.height / 2))
        #expect(copy.pixels == .zero, "read at the screen's own pixels, nothing blended")
    }

    @Test func aPageTooSmallHasNoCorner() {
        #expect(PagePicture.toolbarCorner(page: CGSize(width: 10, height: 800), scrollbarWidth: 15) == nil)
        #expect(PagePicture.toolbarCorner(page: CGSize(width: 800, height: 8)) == nil)
        #expect(PagePicture.toolbarCorner(page: .zero) == nil)
        #expect(PagePicture.overview(page: .zero) == nil)
    }

    /// A wide page: its middle at the card's shape, 316 pixels across instead of the whole page at 2560.
    @Test func theThumbnailIsTheTopMiddleAtItsOwnSize() throws {
        let copy = try #require(PagePicture.thumbnail(page: CGSize(width: 2000, height: 800), scale: 2, aspect: 158.0 / 105, limit: limit))
        #expect(copy.rect == CGRect(x: 398, y: 0, width: 1203, height: 799))
        #expect(copy.pixels == CGSize(width: 316, height: 210))
    }

    /// A tall page: its full width, from the top.
    @Test func aTallPageGivesItsTop() throws {
        let copy = try #require(PagePicture.thumbnail(page: CGSize(width: 600, height: 1200), scale: 2, aspect: 1.5, limit: limit))
        #expect(copy.rect == CGRect(x: 0, y: 0, width: 600, height: 400))
        #expect(copy.pixels == CGSize(width: 315, height: 210))
    }

    /// A narrow split pane on a 1x display isn't blown up.
    @Test func aSmallPageKeepsItsPixels() throws {
        let copy = try #require(PagePicture.thumbnail(page: CGSize(width: 150, height: 400), scale: 1, aspect: 1.5, limit: limit))
        #expect(copy.pixels == CGSize(width: 150, height: 100))
        #expect(PagePicture.thumbnail(page: CGSize(width: 150, height: 400), scale: 1, aspect: 0, limit: limit) == nil)
        #expect(PagePicture.thumbnail(page: .zero, scale: 2, aspect: 1.5, limit: limit) == nil)
    }
}
