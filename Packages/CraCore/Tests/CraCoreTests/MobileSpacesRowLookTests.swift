import Testing
import CraCore

/// The synced Spaces' rows as Arc Search's (#1744): the reporter thought them bigger and heavier than Arc Search's, then
/// found an Arc Search screenshot of them. Measured, they are the same: regular, 18 pt, the icons and titles where Arc
/// put them.
@Suite struct MobileSpacesRowLookTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1744"))
    func syncedRowsAreArcSearchs() {
        typealias Row = MobileSpaces.RowLook
        #expect(Row.text == .init(size: 18, weight: .regular))
        #expect(Row.icon == 21 && Row.side == 29 && Row.gap == 11 && Row.pitch == 56)
        #expect(Row.textX == 61)
        #expect(Row.readout(text: Row.text, icon: Row.icon, side: Row.side, gap: Row.gap, pitch: Row.pitch)
                == "title 18 regular; icon 21 at x 29; title at x 61; rows 56 apart")
        // Medium, as the report asked, reads differently.
        #expect(Row.readout(text: .init(size: 18, weight: .medium), icon: 21, side: 29, gap: 11, pitch: 56.5)
                == "title 18 medium; icon 21 at x 29; title at x 61; rows 56.5 apart")
    }
}
