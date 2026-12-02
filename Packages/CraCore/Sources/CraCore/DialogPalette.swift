import Foundation

/// The colours of Arc's Dialogs card (Quit, Delete Space, Delete Live Folder and the other confirmation sheets) for
/// the window's appearance. Arc draws the card in its `PopoverBackground` colour, which is #161C2F in Dark mode and
/// #FAFBFF in Light (ARCUI and ARCClients_BaseAssets asset catalogs, Arc 1.174.3), so the sheet is dark only in Dark mode.
///
/// Dark: Arc 1.172.1's Quit, Delete Space and Delete Live Folder sheets, 7 Nov 2026 (#224, docs/arc-reverse-engineering.md
/// "Confirmation dialogs"). Light: Arc's Quit sheet with the Mac in Light mode, the reporter's 2x capture, 30 Nov 2026
/// (#990): card #FAFBFF, title #191B1F, button titles #171717, Cancel and "Quit, and don't ask again" white on a 1 pt
/// #DBDBDB edge with a 1.5 pt #E2E2E2 lip, ESC key #E5E5E5 with #727272 letters. Quit keeps its blue (#3239FB, key
/// #464DFB edged #6B71FE) on a #3438B2 lip.
///
/// Not in that capture, so derived: body text is Arc's `BaseSecondary`, 70 % of the title ink over the card (in Dark
/// mode that gives the measured #B8B9C4); disabled titles are Arc's light `MenuDisabledText` (171,171,171); Delete's lip
/// darkens its red as Quit's lip darkens its blue; a hovered white button takes 5 % black.
public struct DialogPalette: Equatable, Sendable {
    public var card: RGB
    public var title: RGB
    public var body: RGB
    /// Secondary button titles (Cancel), enabled and disabled.
    public var label: RGB
    public var labelDisabled: RGB
    public var secondaryFill: RGB
    public var secondaryEdge: RGB
    /// The darker strip 1.5 pt under a secondary button; Dark mode's has none.
    public var secondaryLip: RGB?
    public var secondaryBadge: RGB
    /// The letters on a secondary button's key (ESC), enabled and disabled.
    public var secondaryKey: RGB
    public var secondaryKeyDisabled: RGB
    /// What a hovered secondary button is tinted with, and how much.
    public var secondaryHover: RGB
    public var secondaryHoverAlpha: Double
    public var accentFill: RGB
    public var accentEdge: RGB
    public var accentBadge: RGB
    public var accentLip: RGB
    public var destructiveFill: RGB
    public var destructiveLip: RGB
    /// The text field of a dialog that asks for a name: fill, edge, text.
    public var fieldFill: RGB
    public var fieldEdge: RGB
    public var fieldText: RGB
    /// The unticked box of Arc's older sheet's checkbox (the share warning) and its label.
    public var checkboxFill: RGB
    public var checkboxLabel: RGB
    /// The arrow from the extension to the app on the install sheet (#998). Dark: #575B6B, measured on Arc 1.176.0's 2x
    /// capture (30 Nov 2026), which is the title ink at 28 % over the card; Light, not captured, is the same mix.
    public var arrow: RGB
    /// The fill of Dia's "It can:" box on the install sheet (#998): Dia draws it #272727 on its #1C1C1C card (2x capture,
    /// 30 Nov 2026), 5 % white over the card. On Arc's cards, 5 % of the title ink over the card.
    public var listFill: RGB
    public var isDark: Bool

    public static let dark = DialogPalette(dark: true)
    public static let light = DialogPalette(dark: false)

    public init(dark: Bool) {
        func hex(_ value: UInt32) -> RGB {
            RGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
        }
        isDark = dark
        accentFill = hex(0x3239FB)
        accentEdge = hex(0x5B61FD)
        accentBadge = hex(0x464DFB)
        destructiveFill = hex(0xF53516)
        if dark {
            card = hex(0x161C2F)
            title = hex(0xFFFFFF)
            body = hex(0xB8B9C4)
            label = hex(0xEBEBEF)
            labelDisabled = hex(0x5B5C7F)
            secondaryFill = hex(0x302F60)
            secondaryEdge = hex(0x6362A9)
            secondaryLip = nil
            secondaryBadge = hex(0x4E4C77)
            secondaryKey = hex(0xB7B7DD)
            secondaryKeyDisabled = hex(0x5F6193)
            secondaryHover = .white
            secondaryHoverAlpha = 0.1
            accentLip = hex(0x2C3475)
            destructiveLip = hex(0x41232A)
            fieldFill = hex(0x383E4F)
            fieldEdge = hex(0x737884)
            fieldText = .white
            checkboxFill = hex(0x2D3243)
            checkboxLabel = hex(0xDBDCDF)
        } else {
            card = hex(0xFAFBFF)
            title = hex(0x191B1F)
            body = card.mixed(with: .black, 0.7)
            label = hex(0x171717)
            labelDisabled = hex(0xABABAB)
            secondaryFill = hex(0xFFFFFF)
            secondaryEdge = hex(0xDBDBDB)
            secondaryLip = hex(0xE2E2E2)
            secondaryBadge = hex(0xE5E5E5)
            secondaryKey = hex(0x727272)
            secondaryKeyDisabled = hex(0xABABAB)
            secondaryHover = .black
            secondaryHoverAlpha = 0.05
            accentLip = hex(0x3438B2)
            // Quit's lip keeps 71 % of its blue's brightness (#3239FB → #3438B2): Delete's red, likewise.
            destructiveLip = RGB(destructiveFill.r * 0.71, destructiveFill.g * 0.71, destructiveFill.b * 0.71)
            // A field is drawn like the white buttons beside it.
            fieldFill = hex(0xFFFFFF)
            fieldEdge = hex(0xDBDBDB)
            fieldText = hex(0x171717)
            checkboxFill = hex(0xE5E5E5)
            checkboxLabel = hex(0x171717)
        }
        arrow = dark ? hex(0x575B6B) : card.mixed(with: title, 0.28)
        listFill = card.mixed(with: title, 0.05)
    }
}
