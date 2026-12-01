import CoreGraphics
import CraCore
import Foundation
import Testing

/// Settings ▸ Extensions ▸ Side panels ▸ "Show the side panel's name above its page": Dia 1.59's header above a
/// card of the page alone, behind a switch that is off by default, which keeps Cra's card as it was.
struct ExtensionSidePanelLookTests {
    /// Off by default and in an older settings.json; on, it is saved, read back and named in a usage report.
    @Test func theSettingIsOffByDefault() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!fresh.sidePanelHeaderAbove)
        #expect(ExtensionSidePanelLook(headerAbove: fresh.sidePanelHeaderAbove) == .headerInCard)
        var s = AppSettings()
        #expect(!s.sidePanelHeaderAbove)
        s.sidePanelHeaderAbove = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.sidePanelHeaderAbove)
        #expect(ExtensionSidePanelLook(headerAbove: back.sidePanelHeaderAbove) == .headerAbove)
        #expect(UsageStats.reportedSettings.contains("sidePanelHeaderAbove"))
        #expect(UsageStats.changedSettings(s)["sidePanelHeaderAbove"] == "true")
        #expect(UsageStats.changedSettings(AppSettings())["sidePanelHeaderAbove"] == nil)
    }

    /// Off, the card is the one Cra always drew: a 36 pt header at its top with the icon 12 pt in, the name 8 pt
    /// after it in 13 pt medium, an 11 pt ✕ in a 26 pt button 8 pt from the edge, a hairline, and the page under them.
    @Test func offKeepsTheCardAsItWas() {
        let look = ExtensionSidePanelLook.headerInCard
        let l = look.layout(size: CGSize(width: 360, height: 800), titleHeight: 16, scale: 1)
        #expect(l.card == CGRect(x: 0, y: 0, width: 360, height: 800))
        #expect(l.header == CGRect(x: 0, y: 764, width: 360, height: 36))
        #expect(l.icon == CGRect(x: 12, y: 10, width: 16, height: 16))
        #expect(l.title == CGRect(x: 36, y: 10, width: 326 - 8 - 36, height: 16))
        #expect(l.closeButton == CGRect(x: 326, y: 5, width: 26, height: 26))
        #expect(l.hairline == CGRect(x: 0, y: 763, width: 360, height: 1))
        #expect(l.page == CGRect(x: 0, y: 0, width: 360, height: 763))
        #expect(look.titleSize == 13 && look.titleIsMedium)
        #expect(look.closeGlyphSize == 11 && look.closeAlpha == 0.7)
        // Its frames are not moved onto the pixel grid: a 17 pt name sits half a point off at 1x, as it always did.
        #expect(look.layout(size: CGSize(width: 360, height: 800), titleHeight: 17, scale: 1).title.minY == 9.5)
    }

    /// On, Dia's numbers (1 Dec 2026, its 2x capture of Claude's panel): a 40 pt header above the card on the
    /// window's colour, the icon 12 pt in and centred, the name 16 pt after it in 13 pt regular, a 15 pt ✕ centred
    /// 19 pt from the edge; the card starts under the header, as wide as the panel, and holds only the page.
    @Test func onPutsTheHeaderAboveACardOfThePageAlone() {
        let look = ExtensionSidePanelLook.headerAbove
        let l = look.layout(size: CGSize(width: 360, height: 800), titleHeight: 16)
        #expect(l.header == CGRect(x: 0, y: 760, width: 360, height: 40))
        #expect(l.card == CGRect(x: 0, y: 0, width: 360, height: 760))
        #expect(l.page == l.card)
        #expect(l.hairline == nil)
        #expect(l.icon == CGRect(x: 12, y: 12, width: 16, height: 16))
        #expect(l.title == CGRect(x: 44, y: 12, width: 360 - 32 - 8 - 44, height: 16))
        #expect(l.closeButton == CGRect(x: 328, y: 7, width: 26, height: 26))
        #expect(l.closeButton.midX == 360 - 19 && l.closeButton.midY == l.icon.midY)
        #expect(look.titleSize == 13 && !look.titleIsMedium)
        #expect(look.closeGlyphSize == 15 && look.closeAlpha == 0.55)
    }

    /// On, the header and the card meet on a whole pixel at 1x and at 2x, whatever the panel's height and the
    /// name's text height.
    @Test(arguments: [1.0, 2.0])
    func onLandsOnWholePixels(scale: Double) {
        let s = CGFloat(scale)
        let l = ExtensionSidePanelLook.headerAbove.layout(size: CGSize(width: 333, height: 700.75), titleHeight: 17, scale: s)
        for v in [l.header.minY, l.card.maxY, l.title.minY, l.icon.minY, l.closeButton.minY] {
            #expect((v * s).rounded() == v * s, "\(v) is off the pixel grid at \(scale)x")
        }
        #expect(l.card.maxY == l.header.minY)
        #expect(l.title.minY == (s == 1 ? 12 : 11.5))
    }
}
