import CoreGraphics
import CraCore
import Foundation
import Testing

/// The theme editor grows and fades in from where it was opened, as the reporter's recording of Arc on #942 shows;
/// it appeared at once before.
struct ThemeEditorRevealTests {
    /// Arc's card, frame by frame (its height over its own, ~23 ms apart from the first frame it shows): the spring
    /// from nothing follows it within 0.04, overshoots by under 2 % and rests by half a second.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func itGrowsOnArcsSpring() {
        // Times from the spring's start (the fit put it 48 ms before the first frame that shows the card).
        let arc: [(TimeInterval, CGFloat)] = [(0.048, 0.255), (0.076, 0.461), (0.094, 0.596), (0.123, 0.733),
                                              (0.144, 0.884), (0.168, 0.947), (0.191, 0.967), (0.219, 1.006),
                                              (0.243, 1.014), (0.271, 1.016), (0.294, 1.014), (0.339, 1.010),
                                              (0.386, 1.004), (0.476, 1.002), (0.551, 1.0)]
        for (t, h) in arc { #expect(abs(ThemeEditorReveal.scale(at: t) - h) < 0.04, "at \(t) s") }
        #expect(ThemeEditorReveal.scale(at: 0) == 0)
        let peak = stride(from: 0.0, through: 0.6, by: 0.005).map { ThemeEditorReveal.scale(at: $0) }.max()!
        #expect(peak > 1.005 && peak < 1.025)
        #expect(abs(ThemeEditorReveal.scale(at: 0.5) - 1) < 0.005)
    }

    /// It fades in with its size, from nothing, and never past opaque (Arc: 0.29, 0.44, 0.61, 0.74, 0.85 over the
    /// first five frames).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func itFadesInWithItsSize() {
        #expect(ThemeEditorReveal.opacity(at: 0) == 0)
        for (t, o) in [(0.048, 0.29), (0.076, 0.44), (0.094, 0.61), (0.123, 0.74), (0.144, 0.85)] as [(TimeInterval, CGFloat)] {
            #expect(abs(ThemeEditorReveal.opacity(at: t) - o) < 0.06, "at \(t) s")
        }
        #expect(ThemeEditorReveal.opacity(at: 0.27) == 1)
        // Core Animation's spring is the same one.
        #expect(abs(ThemeEditorReveal.stiffness - pow(2 * .pi / 0.34, 2)) < 0.001)
        #expect(abs(ThemeEditorReveal.damping - 4 * .pi * 0.78 / 0.34) < 0.001)
    }

    /// It grows from its leading edge at the height of the click that opened it, kept on the card; from a key or
    /// a command, from the card's middle.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func itGrowsFromTheClick() {
        #expect(ThemeEditorReveal.anchor(click: CGPoint(x: 50, y: 300), cardTop: 12, cardBottom: 515) == CGPoint(x: 0, y: 300))
        #expect(ThemeEditorReveal.anchor(click: CGPoint(x: 50, y: -40), cardTop: 12, cardBottom: 515) == CGPoint(x: 0, y: 12))
        #expect(ThemeEditorReveal.anchor(click: CGPoint(x: 50, y: 900), cardTop: 12, cardBottom: 515) == CGPoint(x: 0, y: 515))
        #expect(ThemeEditorReveal.anchor(click: nil, cardTop: 12, cardBottom: 515) == CGPoint(x: 0, y: 263.5))
    }
}

/// The editor stands at the height of the click that opened it, as Arc's (#1196): it was always at the window's top.
struct ThemeEditorPlacementTests {
    @Test
    func theSpacesBrushCentresThePanelUntilItMeetsTheScreenEdge() {
        func bottom(_ click: CGFloat, visible: ClosedRange<CGFloat> = 0...1117) -> CGFloat {
            ThemeEditorPlacement.panelBottom(clickY: click, panelHeight: 534, screenTop: 1117,
                visible: CGRect(x: 0, y: visible.lowerBound, width: 1728, height: visible.upperBound - visible.lowerBound))
        }
        #expect(bottom(910) == 553)  // 30 pt below the top of the display
        #expect(bottom(744) == 476)  // click 373 pt from the top, panel at 107
        #expect(bottom(100) == 0)
        #expect(bottom(910, visible: 90...1084) == 550)  // menu bar
        #expect(bottom(100, visible: 90...1084) == 90)   // Dock
        #expect(bottom(910, visible: 570...1117) == 570)  // only 13 pt to spare
    }

    /// The card's middle at the click, kept 12 pt inside the window; from a key or a command, at the top as before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1196"))
    func itStandsAtTheClick() {
        func top(_ click: CGFloat?, window: CGFloat = 800) -> CGFloat {
            ThemeEditorPlacement.cardTop(click: click, cardHeight: 503, windowHeight: window, margin: 12)
        }
        #expect(top(300) == 48.5)
        #expect(top(40) == 12)
        #expect(top(780) == 285)  // 800 − 12 − 503: flush with the bottom
        #expect(top(nil) == 12)
        // A window too short for the card keeps it at the top.
        #expect(top(300, window: 400) == 12)
        // The reporter's Arc, a click halfway down its 1205 pt window: the card's middle there, 351 pt down.
        #expect(top(602, window: 1205) == 350.5)
    }
}

/// The card is see-through, the page behind it blurred under it, as Arc's (#942); it was the space's theme alone.
struct ThemeEditorCardTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func thePageShowsThroughAsMuchAsArcs() {
        #expect(abs(ThemeEditorCard.tint - 0.423) < 0.001)
        // A step of the page under it moves the card 0.3 of that step.
        let dark = ThemeEditorCard.shade(theme: 56, backdrop: 15), lit = ThemeEditorCard.shade(theme: 56, backdrop: 115)
        #expect(abs((lit - dark) / 100 - 0.3) < 0.001)
        // Arc's card over GitHub's dark page (15) read 41–46 below its pad: a mid-grey theme darkened as Cra's is
        // (0.42 × 132) lands there.
        #expect(abs(ThemeEditorCard.shade(theme: 0.42 * 132, backdrop: 15) - 43.5) < 2)
    }
}


struct ThemeEditorDismissalTests {
    @Test
    func itStartsAtTheVisibleCardAndEndsTransparent() {
        for t in [-0.1, 0] {
            let frame = ThemeEditorDismissal.sample(at: t)
            #expect(frame.scale == 1)
            #expect(frame.opacity == 1)
        }
        for t in [ThemeEditorDismissal.duration, 1] {
            let frame = ThemeEditorDismissal.sample(at: t)
            #expect(frame.scale == ThemeEditorDismissal.endScale)
            #expect(frame.opacity == 0)
        }
    }

    @Test
    func itFadesBeforeTheCardCanCollapseIntoAStrip() {
        var previous = ThemeEditorDismissal.sample(at: 0)
        var firstNearTransparent: CGFloat?
        for step in 1...100 {
            let frame = ThemeEditorDismissal.sample(at: ThemeEditorDismissal.duration * Double(step) / 100)
            #expect(frame.opacity <= previous.opacity)
            #expect(frame.scale <= previous.scale)
            if frame.opacity <= 0.05, firstNearTransparent == nil {
                firstNearTransparent = frame.scale
            }
            previous = frame
        }
        #expect((firstNearTransparent ?? 0) > 0.58)
    }

    /// From a Spaces page card the editor stands flush with the card's right edge, as Arc's, also past the window's
    /// edge; but a card near the screen's right edge put the editor past the screen's, its pad and swatches out of
    /// reach (#1984). It then stands against the card's left edge instead, so the card it colours stays in sight, and
    /// where neither side has room it is kept on the screen.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1984"))
    func besideACardItStaysOnTheScreen() {
        func x(_ minX: CGFloat, _ maxX: CGFloat, screen: ClosedRange<CGFloat> = 0...1920) -> CGFloat {
            ThemeEditorPlacement.besideCard(cardMinX: minX, cardMaxX: maxX, panelWidth: 382, side: 13.5,
                                            screenMinX: screen.lowerBound, screenMaxX: screen.upperBound)
        }
        // Room on the right: flush with the card's right edge, as before (Arc's Games card at 1339 in a window ending at 1491).
        #expect(x(1100, 1339) == 1339)
        // Exactly room: the card's right edge on the screen's, the shadow's margin past it.
        #expect(x(1300, 1551.5) == 1551.5)
        // The reporter's last card (1460–1700 on a 1920 pt screen): its editor ran to 2082. Now it stands to the card's left.
        #expect(x(1460, 1700) == 1078)
        // On a screen to the left of the main one, the same.
        #expect(x(-460, -220, screen: -1920...0) == -842)
        // No room on either side (a narrow screen): kept on it, its card's right edge on the screen's.
        #expect(x(300, 540, screen: 0...800) == 431.5)
        // A screen narrower than the editor: its left edge stays on it.
        #expect(x(50, 250, screen: 0...300) == -13.5)
    }
}
