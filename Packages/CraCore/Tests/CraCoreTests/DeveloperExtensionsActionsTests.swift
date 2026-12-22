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
}
