import CoreGraphics
import CraCore
import Testing

/// The Little Window's extensions popover and its address pill's left slot, measured on Arc 1.175.0 (#1157).
struct LittleExtensionsMenuTests {
    /// The puzzle piece shows only while the page's profile has an extension to list; Cra drew it always and a
    /// click did nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1157"))
    func thePuzzleShowsOnlyWithExtensions() {
        #expect(!LittleExtensionsMenu.showsButton(extensions: 0))
        #expect(LittleExtensionsMenu.showsButton(extensions: 1))
    }

    /// Arc's popover with 20 extensions: a 250 x 316 pt body under the arrow (the list's 300 pt, 8 above and 8
    /// below), its arrow's tip under the puzzle's centre (x 1482 of a window at 20), 2.5 pt below the 47 pt strip.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1157"))
    func thePopoverHangsUnderThePuzzle() {
        let f = LittleExtensionsMenu.frame(rows: 20, buttonMidX: 1462.5, stripBottom: 47, windowWidth: 1688)
        #expect(f.width == 250)
        #expect(f.minX == 1462.5 - 125)
        // From the strip's edge: the tip 2.5 pt down, the body 8 pt down, so the frame keeps to whole points.
        #expect(f.minY == 47)
        #expect(LittleExtensionsMenu.bodyTop == 8)
        #expect(f.height == 324)
        #expect(LittleExtensionsMenu.arrowX(buttonMidX: 1462.5, popoverMinX: f.minX) == 125)
        // A few rows: the whole list, no scrolling.
        #expect(LittleExtensionsMenu.listHeight(rows: 3) == 120)
        #expect(LittleExtensionsMenu.listHeight(rows: 8) == 300)
        #expect(LittleExtensionsMenu.bodyHeight(rows: 1) == 56)
    }

    /// In a narrow window the body stays inside it and the arrow still points at the button.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1157"))
    func aNarrowWindowKeepsThePopoverInside() {
        let f = LittleExtensionsMenu.frame(rows: 2, buttonMidX: 380, stripBottom: 46, windowWidth: 420)
        #expect(f.maxX == 420)
        #expect(LittleExtensionsMenu.arrowX(buttonMidX: 380, popoverMinX: f.minX) == 210)
        // Never under the rounded corner.
        #expect(LittleExtensionsMenu.arrowX(buttonMidX: 419, popoverMinX: f.minX) == 250 - 12 - 5.5)
    }

    /// Rows are 234 pt wide, 8 pt in, 40 pt tall, by name as Arc lists them ("1Password" first, "adtraction" before
    /// "Ahrefs").
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1157"))
    func rowsGoByName() {
        #expect(LittleExtensionsMenu.rowRect(1) == CGRect(x: 8, y: 40, width: 234, height: 40))
        let names = LittleExtensionsMenu.order(["Vercel", "Ahrefs SEO Toolbar", "1Password", "adtraction"]) { $0 }
        #expect(names == ["1Password", "adtraction", "Ahrefs SEO Toolbar", "Vercel"])
    }

    /// The profile indicator sits at the pill's left, where the magnifier or the padlock would be; Cra drew it
    /// at the right beside the puzzle. An insecure page's padlock then goes in the label, before the address.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1157"))
    func theProfileIndicatorTakesTheLeftSlot() {
        #expect(LittleAddressAccessory.pick(showsProfile: true, insecure: false) == .profileIndicator)
        #expect(LittleAddressAccessory.pick(showsProfile: true, insecure: true) == .profileIndicator)
        #expect(LittleAddressAccessory.pick(showsProfile: false, insecure: true) == .insecureIcon)
        #expect(LittleAddressAccessory.pick(showsProfile: false, insecure: false) == .search)
        #expect(LittleAddressAccessory.padlockInLabel(showsProfile: true, insecure: true))
        #expect(!LittleAddressAccessory.padlockInLabel(showsProfile: false, insecure: true))
        #expect(!LittleAddressAccessory.padlockInLabel(showsProfile: true, insecure: false))
    }
}
