import CraCore
import Testing

/// The iPhone widgets carry Cra's mark (GitHub #1949): the Lock Screen ones showed a magnifying glass.
struct MobileWidgetLookTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1949"))
    func everyWidgetShowsCrasMark() {
        for family in MobileWidgetLook.Family.allCases {
            guard case .mark = MobileWidgetLook.glyph(family) else { Issue.record("\(family) has no mark"); continue }
        }
    }

    /// The Lock Screen draws in one colour: the mark's outline there, its colours on the Home Screen.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1949"))
    func theLockScreenShowsTheMarksOutline() {
        #expect(MobileWidgetLook.glyph(.lockCircular) == .mark(outline: true))
        #expect(MobileWidgetLook.glyph(.lockRectangular) == .mark(outline: true))
        #expect(MobileWidgetLook.glyph(.small) == .mark(outline: false))
        #expect(MobileWidgetLook.label(.lockRectangular) == "Search")
        #expect(MobileWidgetLook.label(.lockCircular) == nil)
    }

    /// The round Lock Screen widget, the one beside the clock, is Cra's mark alone (#2063): no magnifying glass, no
    /// words. Its gallery entry and the widget on the Lock Screen are the same view, so the gallery shows the mark too.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2063"))
    func theRoundLockScreenWidgetIsCrasMarkAlone() {
        #expect(MobileWidgetLook.glyph(.lockCircular) == .mark(outline: true))
        #expect(MobileWidgetLook.label(.lockCircular) == nil)
    }
}
