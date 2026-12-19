import Testing
@testable import CraCore

/// Arc's press on the sidebar's buttons (#1750).
@Suite struct SidebarButtonPressTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func theFillShrinksWhileHeldAndGrowsBack() {
        #expect(SidebarButtonPress.scale(pressed: false) == 1)
        #expect(SidebarButtonPress.scale(pressed: true) == SidebarButtonPress.fillScale)
        // About a point in on every side of Arc's 30 pt hovered fill.
        #expect(SidebarButtonPress.fillScale > 0.9 && SidebarButtonPress.fillScale < 0.96)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func draggedOffTheButtonTheFillGrowsBack() {
        #expect(SidebarButtonPress.scale(pressed: true, inside: false) == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func backAndForwardPushTheirArrowTheWayItPoints() {
        #expect(SidebarButtonPress.nudge(.back) < 0)
        #expect(SidebarButtonPress.nudge(.forward) > 0)
        #expect(SidebarButtonPress.nudge(.back) == -SidebarButtonPress.nudge(.forward))
        #expect(abs(SidebarButtonPress.nudge(.forward)) >= 2.5 && abs(SidebarButtonPress.nudge(.forward)) <= 3.5)
        #expect(SidebarButtonPress.nudge(.other) == 0)
    }

    /// giladgd on #1750, measured in Arc 1.178.2: a held button's glyph turns almost opaque, from Arc's resting 57 %.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func aHeldButtonsGlyphTurnsNearlyOpaque() {
        #expect(SidebarButtonPress.glyphOpacity(resting: 0.59, pressed: true) == 0.92)
        #expect(SidebarButtonPress.glyphOpacity(resting: 0.26, pressed: true) == 0.92, "from the background's paler tone too")
        #expect(SidebarButtonPress.glyphOpacity(resting: 0.59, pressed: false) == 0.59, "let go, it is drawn as before")
        #expect(SidebarButtonPress.glyphOpacity(resting: 1, pressed: true) == 1, "a solid tint never gets lighter")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1750"))
    func itTakesTheReportersHundredFiftyMilliseconds() {
        #expect(SidebarButtonPress.duration == 0.15)
    }
}
