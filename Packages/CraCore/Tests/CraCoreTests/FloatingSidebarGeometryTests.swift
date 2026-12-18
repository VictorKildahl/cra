import CoreGraphics
import CraCore
import Testing

/// Where the pointer brings the hidden sidebar out, and where it lets it go (Arc 1.170–1.172.2).
/// The controller's side of it runs in Tests/FloatingSidebarTests.swift.
struct FloatingSidebarGeometryTests {
    /// The shell's bounds, away from zero so window-local and shell-local can't be mixed up.
    let bounds = CGRect(x: 20, y: 10, width: 1400, height: 880)

    @Test(arguments: [(20.0, true), (30.0, true), (30.1, false), (16.0, true), (15.9, false)])
    func theStripIsTheMarginAndFourPointsOutside(x: Double, reveals: Bool) {
        #expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: x, y: 100), in: bounds) == reveals)
    }

    @Test func edgeToEdgeTheStripIsFivePoints() {
        #expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 25, y: 100), in: bounds, edgeToEdge: true))
        #expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 25.1, y: 100), in: bounds, edgeToEdge: true))
        #expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 22, y: 9.9), in: bounds))
        #expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 22, y: 890.1), in: bounds))
    }

    /// Over a video in full screen in the window too, as Arc 1.172.1 (#315); reported as unintended in #1547, kept.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/315"), .bug("https://github.com/VictorKildahl/cra/issues/1547"))
    func itComesOutOverAFullscreenPage() {
        #expect(FloatingSidebarGeometry.mayReveal(sidebarShown: false, pageFullscreen: false))
        #expect(FloatingSidebarGeometry.mayReveal(sidebarShown: true, pageFullscreen: true))
        #expect(!FloatingSidebarGeometry.mayReveal(sidebarShown: true, pageFullscreen: false))
    }

    /// Capture (⇧⌘2) up over the page: a selection dragged to the edge leaves the hidden sidebar in.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1583"))
    func captureKeepsThePointerFromBringingItOut() {
        #expect(!FloatingSidebarGeometry.pointerMayReveal(capturing: true))
        #expect(FloatingSidebarGeometry.pointerMayReveal(capturing: false))
    }

    /// Arc 1.172.2, a 264 pt sidebar: out with the pointer 250 pt left of the window, not at 270,
    /// and a sidebar that is out leaves at 252–257.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"),
          arguments: [(15.9, 100.0, true), (16.0, 100.0, false), (-80.0, 100.0, true), (-236.0, 100.0, true),
                      (-236.1, 100.0, false), (-80.0, 9.9, false), (-80.0, 890.1, false), (300.0, 100.0, false)])
    func besideTheWindowIsOffTheEdge(x: Double, y: Double, off: Bool) {
        #expect(FloatingSidebarGeometry.isOffLeftEdge(CGPoint(x: x, y: y), in: bounds, sidebarWidth: 264) == off)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func aSidebarThatIsOutStaysWhileThePointerIsBesideTheWindow() {
        func hides(_ x: CGFloat, _ y: CGFloat, buttons: Int = 0) -> Bool {
            FloatingSidebarGeometry.shouldHide(at: CGPoint(x: x, y: y), in: bounds, sidebarWidth: 264, pressedMouseButtons: buttons)
        }
        #expect(!hides(-80, 100))
        #expect(!hides(18, 100), "the strip's 4 pt outside the window keep it too")
        #expect(hides(-236.1, 100), "further left than the sidebar is wide")
        #expect(hides(-80, 890.1) && hides(-80, 9.9), "above and below the window")
        #expect(!hides(-80, 890.1, buttons: 1), "a held button keeps it wherever the pointer is")
        #expect(!hides(365, 100) && hides(365.1, 100), "over the window: 81 pt past the sidebar (#293)")
    }

    /// Arc 1.172.2 (11 Nov 2026, frames of a 264 pt sidebar): the floating sidebar rests 5–6 pt inside the
    /// window (x 5.5 to 269.5, its top at 5.5) and its reveal swings 4 pt past that (peak 274 for 270), so
    /// its left edge stops short of the page, which starts 10 pt in. Cra's rested 8 pt in and swung 2 % of
    /// a wider sidebar's way (6.4 pt): at the peak 2–3 pt of the page showed left of it for a few frames.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"), arguments: [200.0, 264.0, 328.0, 480.0, 700.0])
    func theRevealsPeakNeverUncoversThePage(sidebarWidth: Double) {
        let pageEdge = 10.0
        #expect(FloatingSidebarGeometry.margin + FloatingSidebarGeometry.revealOvershoot(sidebarWidth: sidebarWidth) <= pageEdge - 0.5)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func theRevealSwingsArcsFourPoints() {
        #expect(FloatingSidebarGeometry.margin == 5)
        #expect(abs(FloatingSidebarSpring.arc.overshoot - 0.0154) < 0.0003, "Arc: 274 for 270")
        #expect(abs(FloatingSidebarGeometry.revealOvershoot(sidebarWidth: 264) - 4.15) < 0.1)
        #expect(abs(FloatingSidebarGeometry.revealOvershoot(sidebarWidth: 328) - 4.15) < 0.05, "no further for Cra's wider sidebar")
        #expect(abs(FloatingSidebarGeometry.revealOvershoot(sidebarWidth: 600) - 4.15) < 0.05)
        #expect(FloatingSidebarGeometry.revealOvershoot(sidebarWidth: 150) < 2.5, "a narrow one swings its own 1.54 %")
    }

    /// At a page margin narrower than Arc's 5 pt (Ideas #366) the sidebar rests on the page card's edge. It
    /// rested 5 pt in whatever the margin: at 4 pt a 1 pt strip of the page showed between the window's rim
    /// and the sidebar, at 1 pt a 4 pt one. From 5 pt up, and where the card fills the window, it is Arc's.
    @Test(arguments: [(1.0, 1.0), (2, 2), (4, 4), (5, 5), (6, 5), (10, 5), (0, 1), (.nan, 5)])
    func itRestsOnTheCardsEdgeAtANarrowMargin(margin: Double, rest: Double) {
        #expect(FloatingSidebarGeometry.rest(pageMargin: margin, fillsWindow: false) == CGFloat(rest),
                "no strip of the page between the window's rim and the floating sidebar at a \(margin) pt margin")
        #expect(FloatingSidebarGeometry.rest(pageMargin: margin, fillsWindow: true) == 5, "edge to edge and full screen: Arc's 5 pt")
    }

    /// The page card's corner never shows round the sidebar's: at a narrow margin the card's corners follow
    /// the window's (8 pt at 4 pt in a 12 pt window corner) and the sidebar's 12 pt cut inside them, a wedge of
    /// the page in each corner. Every point of the card's corner arc lies under the sidebar, at every margin
    /// and both window corners (12 pt up to macOS 15, 16 pt on macOS 26); at Arc's margin it is Arc's 12 pt.
    @Test(arguments: [12.0, 16.0])
    func thePageCardsCornerStaysUnderIt(windowRadius: Double) {
        for margin in stride(from: 1.0, through: 10, by: 1) {
            let inset = CGFloat(PageMargin.inset(margin: margin, fillsWindow: false))
            let card = CGFloat(PageMargin.cardRadius(margin: margin, windowRadius: windowRadius, base: 6))
            let rest = FloatingSidebarGeometry.rest(pageMargin: margin, fillsWindow: false)
            let corner = FloatingSidebarGeometry.cornerRadius(rest: rest, cardInset: inset, cardRadius: card)
            #expect(corner >= 6 && corner == corner.rounded(), "margin \(margin): \(corner)")
            if rest == inset {
                #expect(corner == card, "standing on the card's edge its corners are the card's at a \(margin) pt margin (window corner \(windowRadius)): \(corner), not \(card)")
            } else {
                #expect(corner <= 12, "inside the card's edge it is never rounder than Arc's 12 pt (margin \(margin)): \(corner)")
            }
            // The sidebar's corner arc stays inside the window's own rounded outline, which clips it.
            for step in 0...90 {
                let a = Double(step) * .pi / 180
                let x = rest + corner - corner * CGFloat(cos(a)), y = rest + corner - corner * CGFloat(sin(a))
                let w = CGFloat(windowRadius), dx = w - x, dy = w - y
                let inside = dx <= 0 || dy <= 0 || (dx * dx + dy * dy).squareRoot() <= w + 0.001
                #expect(inside, "the sidebar's corner cut off by the window's at a \(margin) pt margin (window corner \(windowRadius), sidebar corner \(corner), \(step)°)")
            }
            // The card's corner arc, from the window's corner: centre (inset + card) in both ways.
            for step in 0...90 {
                let a = Double(step) * .pi / 180
                let x = inset + card - card * CGFloat(cos(a)), y = inset + card - card * CGFloat(sin(a))
                // Under the sidebar: inside its edges, and inside its corner's arc where that applies.
                let dx = rest + corner - x, dy = rest + corner - y
                let under = x >= rest - 0.001 && y >= rest - 0.001 && (dx <= 0 || dy <= 0 || (dx * dx + dy * dy).squareRoot() <= corner + 0.001)
                #expect(under, "a wedge of the page shows round the floating sidebar's corner at a \(margin) pt margin (window corner \(windowRadius), sidebar corner \(corner), \(step)°)")
            }
        }
        let arc = FloatingSidebarGeometry.cornerRadius(rest: 5, cardInset: 10, cardRadius: 6)
        #expect(arc == 12 && FloatingSidebarGeometry.cornerRadius == 12, "Arc's margin: Arc's 12 pt")
        #expect(FloatingSidebarGeometry.cornerRadius(rest: 4, cardInset: 4, cardRadius: 8) == 8, "on the card's edge it is the card's own")
        #expect(FloatingSidebarGeometry.cornerRadius(rest: 1, cardInset: 1, cardRadius: 15) == 15,
                "in a 16 pt window corner at 1 pt too: the card's 15, not Arc's squarer 12 reaching past it into the rim")
        #expect(FloatingSidebarGeometry.cornerRadius(rest: 3, cardInset: 3, cardRadius: 13) == 13, "and at 3 pt the card's 13")
        #expect(FloatingSidebarGeometry.cornerRadius(rest: 5, cardInset: 0, cardRadius: 0) == 12, "a card that fills the window: Arc's")
        #expect(FloatingSidebarGeometry.cornerRadius(rest: 5, cardInset: 0, cardRadius: 16) == 12, "and with Rounded corners (#582)")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func theSpringIsArcsUpToArcsTravelAndDampedMorePastIt() {
        #expect(FloatingSidebarSpring.reveal(travel: 269) == .arc)
        #expect(FloatingSidebarSpring.reveal(travel: 120) == .arc)
        let wide = FloatingSidebarSpring.reveal(travel: 333), wider = FloatingSidebarSpring.reveal(travel: 605)
        #expect(wide.stiffness == 1134 && wide.initialVelocity == 9.1)
        #expect(wide.damping > 54 && wider.damping > wide.damping && wider.damping < 2 * 1134.0.squareRoot())
        #expect(FloatingSidebarSpring(stiffness: 100, damping: 40, initialVelocity: 0).overshoot == 0, "an overdamped spring doesn't swing")
        #expect(abs(FloatingSidebarSpring(stiffness: 759, damping: 46.3, initialVelocity: 23.3).overshoot - 0.0199) < 0.0005,
                "the 9 Nov spring swung 2 %")
    }

    @Test func theStripWaitsATenthOfASecond() {
        var dwell = FloatingSidebarRevealDwell()
        // In the strip, out of it at 10.095 (the wait starts over), back in.
        let samples: [(Bool, Double)] = [(true, 10), (true, 10.09), (false, 10.095), (true, 10.1), (true, 10.19), (true, 10.21)]
        let over = samples.map { dwell.sample(inStrip: $0.0, at: $0.1) }
        #expect(over == [false, false, false, false, false, true])
        dwell.reset()
        #expect(dwell.since == nil)
        let again = dwell.sample(inStrip: true, at: 11)
        #expect(!again)
    }

    /// The wait says when it ends, so the sidebar can look then and not at its timer's next look, up to ~43 ms
    /// later for a pointer resting in the strip; a look at that very time ends it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1229"))
    func theStripsWaitSaysWhenItEnds() {
        var dwell = FloatingSidebarRevealDwell()
        #expect(dwell.due == nil, "no wait before the pointer reaches the strip")
        let arrived = dwell.sample(inStrip: true, at: 10.03)
        #expect(!arrived)
        let due = dwell.due
        #expect(due == 10.03 + FloatingSidebarGeometry.revealDwell)
        let later = dwell.sample(inStrip: true, at: 10.08)
        #expect(!later)
        #expect(dwell.due == due, "samples in the strip don't move the end")
        let onTime = dwell.sample(inStrip: true, at: due!)
        #expect(onTime, "a look at the time it gave ends the wait")
        _ = dwell.sample(inStrip: false, at: 10.2)
        #expect(dwell.due == nil, "leaving the strip ends the wait")
    }

    /// Settings ▸ General ▸ "Show the hidden sidebar without waiting" (not in Arc, off by default): no wait in the strip, so
    /// the first look there brings the sidebar out; off keeps Arc's 0.1 s.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1229"))
    func theSettingTakesAwayTheStripsWait() {
        #expect(FloatingSidebarGeometry.revealWait(atOnce: false) == FloatingSidebarGeometry.revealDwell)
        #expect(FloatingSidebarGeometry.revealWait(atOnce: true) == 0)
        #expect(AppSettings().revealHiddenSidebarAtOnce == false, "off by default, as in Arc")
        var dwell = FloatingSidebarRevealDwell()
        dwell.wait = FloatingSidebarGeometry.revealWait(atOnce: true)
        let away = dwell.sample(inStrip: false, at: 10)
        #expect(!away, "nothing comes out away from the strip")
        let arrived = dwell.sample(inStrip: true, at: 10.03)
        #expect(arrived, "the first look in the strip brings it out")
    }


    private func run(_ samples: [(x: CGFloat, y: CGFloat, t: Double)], sidebarWidth: CGFloat = 264) -> [FloatingSidebarOffEdge.Step] {
        var off = FloatingSidebarOffEdge()
        return samples.map { off.sample(CGPoint(x: $0.x, y: $0.y), in: bounds, sidebarWidth: sidebarWidth, at: $0.t) }
    }

    /// Arc: ~150 ms after a pointer thrown 100 pt past the edge comes to rest.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func aThrowPastTheEdgeBringsItOutOnceThePointerRests() {
        let steps = run([(300, 400, 0), (-80, 400, 0.03), (-80, 400, 0.063), (-80, 400, 0.097), (-80, 400, 0.13)])
        #expect(steps == [.away, .waiting, .waiting, .waiting, .reveal], "three looks of the 30 Hz poll after the first")
    }

    /// Arc: ~222 ms after the pointer crossed the edge when it keeps moving, whatever its speed.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func aPointerThatKeepsMovingWaitsLonger() {
        let steps = run([(300, 400, 0), (22, 400, 0.03), (-30, 400, 0.06), (-60, 400, 0.093), (-90, 400, 0.127),
                         (-120, 400, 0.16), (-150, 400, 0.193), (-180, 400, 0.227)])
        #expect(steps == [.away, .away, .waiting, .waiting, .waiting, .waiting, .waiting, .reveal],
                "five looks of the 30 Hz poll after the first")
    }

    /// Arc: a pointer that reaches the zone from above, from below or from further left brings
    /// nothing out, however long it stays and moves there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"),
          arguments: [CGPoint(x: -80, y: 950), CGPoint(x: -80, y: -50), CGPoint(x: -330, y: 400)])
    func onlyAPointerThatLeftTheWindowCounts(from start: CGPoint) {
        let steps = run([(start.x, start.y, 0), (-80, 400, 0.1), (-81, 400, 0.5), (-82, 402, 1), (-82, 402, 2)])
        #expect(steps.allSatisfy { $0 == .away })
    }

    /// Arc: out 40 pt and in again within 30 ms shows nothing, and going back out starts over.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func backOverThePageBeforeTheWaitEndsIsNothing() {
        let steps = run([(300, 400, 0), (-40, 400, 0.02), (60, 400, 0.05), (60, 400, 0.3), (-40, 400, 0.33), (-40, 400, 0.39)])
        #expect(steps == [.away, .waiting, .away, .away, .waiting, .waiting])
    }

    /// Leaving the zone outside the window (above it, or further left) ends it: coming back beside
    /// the window doesn't bring the sidebar out (Arc: T1c then T1d of the 11 Nov run).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func leavingTheZoneOutsideTheWindowEndsIt() {
        let steps = run([(300, 400, 0), (-80, 400, 0.03), (-80, 920, 0.06), (-80, 400, 0.1), (-80, 400, 0.4),
                         (-300, 400, 0.5), (-80, 400, 0.6), (-80, 400, 1)])
        #expect(steps == [.away, .waiting, .away, .away, .away, .away, .away, .away])
    }

    /// A slow exit goes through the strip (the window's own 4 pt outside it included) and on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/350"))
    func theStripLeadsOutToo() {
        let steps = run([(-300, 400, 0), (18, 400, 0.1), (10, 400, 0.13), (10, 400, 0.3)])
        #expect(steps == [.away, .away, .waiting, .reveal])
    }

    @Test func aResetForgetsWhereThePointerWas() {
        var off = FloatingSidebarOffEdge()
        let overThePage = off.sample(CGPoint(x: 300, y: 400), in: bounds, sidebarWidth: 264, at: 0)
        off.reset()
        let besideTheWindow = off.sample(CGPoint(x: -80, y: 400), in: bounds, sidebarWidth: 264, at: 0.03)
        #expect(overThePage == .away && besideTheWindow == .away)
    }

    /// In full screen a hand that brings the pointer to the edge slowly brings the sidebar out as a quick one does, 0.1 s
    /// after it reaches the 5 pt strip, and one that stops 6 pt or more in brings nothing out: Arc 1.178.1 in full screen
    /// with its sidebar hidden (18 Dec 2026, pointer driven 1 pt every 60 ms and 0.5 pt every 80 ms to the edge, and to
    /// rest at 3, 5, 6, 8, 10, 12 and 20 pt) came out at 0, 3 and 5 pt and never from 6 pt on. Cra 1.0.2 did the same on
    /// the same moves, 101–102 ms after the strip (#2001).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2001"), arguments: [(1.0, 0.06, 0.0), (0.5, 0.08, 0.0), (1.0, 0.06, 3.0),
                                                                            (1.0, 0.06, 5.0), (1.0, 0.06, 6.0), (1.0, 0.06, 8.0)])
    func inFullScreenASlowApproachComesOutAsArcs(step: Double, every: Double, stopsAt: Double) {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1084)
        var dwell = FloatingSidebarRevealDwell()
        dwell.wait = FloatingSidebarGeometry.revealWait(atOnce: false)
        var t = 0.0, x = 40.0, enteredStrip: Double?, cameOut: Double?
        func look() {
            let inStrip = FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: x, y: 617), in: screen, edgeToEdge: true)
            if inStrip, enteredStrip == nil { enteredStrip = t }
            if dwell.sample(inStrip: inStrip, at: t), cameOut == nil { cameOut = t }
        }
        while x > stopsAt { look(); t += every; x = max(stopsAt, x - step) }
        // Then it rests there for 1.5 s, looked at 30 times a second.
        for _ in 0..<45 { look(); t += 1.0 / 30 }
        if stopsAt <= 5 {
            let out = try! #require(cameOut), entered = try! #require(enteredStrip)
            #expect(out - entered >= 0.1 && out - entered < 0.1 + every + 0.001, "out \(out - entered) s after the strip")
        } else {
            #expect(cameOut == nil, "resting \(stopsAt) pt in brings nothing out, as in Arc")
        }
    }
}
