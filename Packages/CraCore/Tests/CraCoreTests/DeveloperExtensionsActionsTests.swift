import CoreGraphics
import CraCore
import Testing

struct DeveloperExtensionsActionsTests {
    private typealias Menu = DeveloperExtensionsList

    @Test(.bug("https://github.com/crabrowser/cra/issues/2375")) func emptyMenuOffersBothActionsWithoutDivider() {
        #expect(Menu.separator(rows: 0) == nil)
        #expect(Menu.addRow(rows: 0).minY == 8)
        #expect(Menu.manageRow(rows: 0).minY == 48)
        #expect(Menu.height(rows: 0) == 96)
    }

    @Test(arguments: [1, 2, 5])
    func actionsFollowInstalledExtensions(count: Int) throws {
        let divider = try #require(Menu.separator(rows: count))
        #expect(Menu.rowRect(0).minY == 8)
        #expect(divider.minY == Menu.rowRect(count - 1).maxY + 8)
        #expect(Menu.addRow(rows: count).minY == divider.maxY + 8)
        #expect(Menu.manageRow(rows: count).maxY == Menu.height(rows: count) - 8)
        #expect(Menu.height(rows: count) == CGFloat(113 + count * 40))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2375"))
    func theArrowFollowsThePuzzleWhenAPinMovesIt() {
        let window = CGRect(x: 100, y: 100, width: 1200, height: 800), screen = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let size = CGSize(width: Menu.width, height: Menu.height(rows: 1))
        let before = CGRect(x: 900, y: 850, width: 28, height: 28)
        let after = before.offsetBy(dx: -28, dy: 0)
        for button in [before, after] {
            let place = Menu.placement(button: button, size: size, window: window, screen: screen)
            #expect(place.frame.minX + place.arrowX == button.midX)
            #expect(place.frame.midX == button.midX)
            #expect(place.frame.height == size.height + Menu.arrowHeight)
        }
    }

    /// The arrow stays at the button when the window's edge or the screen's holds the menu back.
    @Test func anEdgeHoldsTheMenuBackAndNotItsArrow() {
        let window = CGRect(x: 100, y: 100, width: 1200, height: 800), screen = CGRect(x: 0, y: 0, width: 1250, height: 1080)
        let size = CGSize(width: Menu.width, height: Menu.height(rows: 1))
        let left = Menu.placement(button: CGRect(x: 150, y: 850, width: 28, height: 28), size: size, window: window, screen: screen)
        #expect(left.frame.minX == window.minX)
        #expect(left.frame.minX + left.arrowX == 164)
        let right = Menu.placement(button: CGRect(x: 1190, y: 850, width: 28, height: 28), size: size, window: window, screen: screen)
        #expect(right.frame.maxX == screen.maxX)
        #expect(right.frame.minX + right.arrowX == 1204)
    }

    /// Under a short screen the menu ends at the screen's bottom, and its rows scroll.
    @Test func aLongListEndsAtTheScreensBottom() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let place = Menu.placement(button: CGRect(x: 900, y: 300, width: 28, height: 28), size: CGSize(width: Menu.width, height: 900),
                                   window: screen, screen: screen)
        #expect(place.frame.minY == 0)
        #expect(place.frame.maxY < 300)
    }
}
