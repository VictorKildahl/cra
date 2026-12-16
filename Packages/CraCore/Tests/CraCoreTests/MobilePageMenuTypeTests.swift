import Testing
import CraCore

/// The page menu's type as Arc Search's (#1744), fitted to the reporter's screenshots of both apps on the same 402 pt
/// iPhone: the address and the rows were bigger and lighter than Arc's, and the tile labels black where Arc's are grey.
@Suite struct MobilePageMenuTypeTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1744"))
    func menuTypeIsArcSearchs() {
        #expect(MobilePageMenu.hostText == .init(size: 14, weight: .medium))
        #expect(MobilePageMenu.rowText == .init(size: 16, weight: .medium))
        #expect(MobilePageMenu.tileText == .init(size: 11, weight: .medium))
        // The tile labels take the restore hint's grey.
        #expect(MobilePageMenu.secondaryInk.light == 0.45 && MobilePageMenu.secondaryInk.dark == 0.5)
        #expect(MobilePageMenu.typeReadout(host: MobilePageMenu.hostText, row: MobilePageMenu.rowText,
                                           tile: MobilePageMenu.tileText, tileGrey: true)
                == "host 14 medium; row 16 medium; tile 11 medium grey")
        // Smaller than the 18 pt regular they were, on both counts.
        #expect(MobilePageMenu.TextStyle(size: 18, weight: .regular).readout == "18 regular")
        #expect(MobilePageMenu.TextStyle(size: 16.5, weight: .semibold).readout == "16.5 semibold")
    }
}
