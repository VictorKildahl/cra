import Testing
@testable import CraCore

struct DialogPaletteTests {
    private func hex(_ c: RGB) -> String {
        String(format: "#%02X%02X%02X", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded()))
    }

    /// Arc's Quit sheet with the Mac in Light mode (the reporter's 2x capture, 30 Nov 2026): a near-white card, white
    /// Cancel on a grey edge and lip, a light grey ESC key, near-black text. Cra's sheet stayed dark navy.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/990"))
    func inLightModeTheSheetIsArcsLightOne() {
        let light = DialogPalette(dark: false)
        #expect(hex(light.card) == "#FAFBFF")
        #expect(hex(light.title) == "#191B1F")
        #expect(hex(light.label) == "#171717")
        #expect(hex(light.secondaryFill) == "#FFFFFF")
        #expect(hex(light.secondaryEdge) == "#DBDBDB")
        #expect(light.secondaryLip.map(hex) == "#E2E2E2")
        #expect(hex(light.secondaryBadge) == "#E5E5E5")
        #expect(hex(light.secondaryKey) == "#727272")
        #expect(hex(light.accentLip) == "#3438B2")
    }

    /// Dark mode keeps the sheet measured from Arc 1.172.1 (#224): nothing changes there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/990"))
    func inDarkModeTheSheetStaysAsItWas() {
        let dark = DialogPalette(dark: true)
        #expect(hex(dark.card) == "#161C2F")
        #expect(hex(dark.title) == "#FFFFFF")
        #expect(hex(dark.body) == "#B8B9C4")
        #expect(hex(dark.label) == "#EBEBEF")
        #expect(hex(dark.secondaryFill) == "#302F60")
        #expect(hex(dark.secondaryEdge) == "#6362A9")
        #expect(dark.secondaryLip == nil)
        #expect(hex(dark.secondaryBadge) == "#4E4C77")
        #expect(hex(dark.secondaryKey) == "#B7B7DD")
        #expect(hex(dark.accentLip) == "#2C3475")
        #expect(dark == .dark)
    }

    /// Body text is Arc's BaseSecondary, 70 % of the title ink over the card, in both appearances: in Dark mode that
    /// is the measured #B8B9C4 (within a level), so Light mode's follows from the light card.
    @Test func bodyTextIsSeventyPercentInkOverTheCard() {
        let dark = DialogPalette(dark: true), light = DialogPalette(dark: false)
        let darkBody = dark.card.mixed(with: .white, 0.7)
        #expect(abs(darkBody.r - dark.body.r) * 255 <= 2 && abs(darkBody.g - dark.body.g) * 255 <= 2 && abs(darkBody.b - dark.body.b) * 255 <= 4)
        #expect(hex(light.body) == hex(light.card.mixed(with: .black, 0.7)))
    }

    /// The install sheet's arrow is Arc's measured #575B6B, the title ink at 28 % over the dark card, and Dia's box is 5 %
    /// of the ink over the card (#998). Light mode takes the same mixes over its own card.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func theInstallSheetsArrowAndBoxAreMixesOfTheInk() {
        let dark = DialogPalette(dark: true), light = DialogPalette(dark: false)
        #expect(hex(dark.arrow) == "#575B6B")
        let darkArrow = dark.card.mixed(with: dark.title, 0.28)
        #expect(abs(darkArrow.r - dark.arrow.r) * 255 <= 2 && abs(darkArrow.g - dark.arrow.g) * 255 <= 2 && abs(darkArrow.b - dark.arrow.b) * 255 <= 2)
        #expect(hex(dark.listFill) == "#222739")
        #expect(hex(light.arrow) == hex(light.card.mixed(with: light.title, 0.28)))
        #expect(hex(light.listFill) == "#EFF0F4")
    }

    /// The blue default button and the red Delete look the same in both appearances, only their lips differ.
    @Test func defaultButtonsKeepTheirColours() {
        let dark = DialogPalette(dark: true), light = DialogPalette(dark: false)
        #expect(dark.accentFill == light.accentFill && dark.accentBadge == light.accentBadge)
        #expect(dark.destructiveFill == light.destructiveFill)
        #expect(light.destructiveLip != dark.destructiveLip)
    }
}
