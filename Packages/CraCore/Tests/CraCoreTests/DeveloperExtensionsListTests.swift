import CoreGraphics
import CraCore
import Testing

/// The developer bar's Extensions popover, as Arc's (GitHub #944).
struct DeveloperExtensionsListTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func extensionsAreListedByNameWhetherPinnedOrNot() {
        let rows = [("uBlock Origin Lite", true), ("iCloud Passwords", false), ("Bitwarden", false), ("bitwarden", true)]
        #expect(DeveloperExtensionsList.order(rows, name: \.0).map(\.0) == ["Bitwarden", "bitwarden", "iCloud Passwords", "uBlock Origin Lite"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func thePopoverHasArcsMeasures() {
        #expect(DeveloperExtensionsList.symbol == "puzzlepiece.extension")
        #expect(DeveloperExtensionsList.width == 250)
        // Two extensions: 123 pt, as Arc's.
        #expect(DeveloperExtensionsList.height(rows: 2) == 123)
        #expect(DeveloperExtensionsList.height(rows: 0) == 43)
        #expect(DeveloperExtensionsList.rowRect(1) == CGRect(x: 0, y: 76, width: 250, height: 40))
        #expect(DeveloperExtensionsList.rowRect(0).midY == 56)
    }
}
