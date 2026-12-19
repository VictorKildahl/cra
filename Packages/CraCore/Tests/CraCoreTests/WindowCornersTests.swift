import CoreGraphics
import CraCore
import Testing

/// The page's corners follow the window's, one corner at a time (#1819, not in Arc; Victor 18 Dec): on macOS 27 a
/// window pushed into a rounded screen corner (the PROLED MacBook Pro's bottom corners) rounds that corner more, and
/// the page card's corner inside it has to stay concentric with it instead of keeping its small corner.
struct WindowCornersTests {
    let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
    /// macOS 27's window corners next to the screen's bottom-right corner: that one rounder, the rest the window's own.
    let atBottomRight = WindowCorners(topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 40)

    /// What the card at Arc's margin (6 pt in a 16 pt window corner) is today, from the window's one radius.
    func arcCard(_ windowRadius: Double) -> Double {
        PageMargin.cardRadius(margin: 10, windowRadius: windowRadius, base: 6, roundness: .arc)
    }

    /// On macOS 26 and earlier there are no per-corner radii: every corner takes the window's one radius, so the card
    /// is exactly what it was before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1819"))
    func windowsWithOneRadiusKeepTheCardAsItWas() {
        let card = window.insetBy(dx: 10, dy: 10)
        let one = WindowCorners(uniform: 16)
        #expect(one.isUniform)
        let radii = one.meeting(card, in: window, within: 10).map(arcCard)
        #expect(radii == WindowCorners(uniform: arcCard(16)))
        #expect(radii == WindowCorners(uniform: 6))
    }

    /// The window pushed into the screen's bottom-right corner: only that card corner rounds more, concentric with the
    /// window's (40 less the 10 pt margin); the other three keep Arc's 6.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1819"))
    func onlyTheCornerByTheScreensCornerRoundsMore() {
        let card = window.insetBy(dx: 10, dy: 10)
        let radii = atBottomRight.meeting(card, in: window, within: 10).map(arcCard)
        #expect(radii == WindowCorners(topLeft: 6, topRight: 6, bottomLeft: 6, bottomRight: 30))
        #expect(!radii.isUniform)
    }

    /// Both bottom corners at once (a window as wide as the screen), each by its own radius.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1819"))
    func eachCornerIndependently() {
        let corners = WindowCorners(topLeft: 16, topRight: 16, bottomLeft: 34, bottomRight: 40)
        let radii = corners.meeting(window.insetBy(dx: 4, dy: 4), in: window, within: 4)
            .map { PageMargin.cardRadius(margin: 4, windowRadius: $0, base: 6, roundness: .arc) }
        #expect(radii == WindowCorners(topLeft: 12, topRight: 12, bottomLeft: 30, bottomRight: 36))
    }

    /// A card corner away from the window's corner (beside the docked sidebar, or a split pane's inner corner) isn't
    /// in the rounder corner: it keeps the window's own round.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1819"))
    func cornersAwayFromTheWindowsCornerKeepTheWindowsOwnRound() {
        let corners = WindowCorners(topLeft: 16, topRight: 16, bottomLeft: 40, bottomRight: 40)
        // Sidebar docked on the left, 240 pt wide: the card's left corners sit beside it.
        let beside = CGRect(x: 240, y: 10, width: 950, height: 780)
        #expect(corners.meeting(beside, in: window, within: 10) == WindowCorners(topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 40))
        // The left pane of a split: its right-hand corners are inner corners.
        let leftPane = CGRect(x: 10, y: 10, width: 585, height: 780)
        #expect(corners.meeting(leftPane, in: window, within: 10) == WindowCorners(topLeft: 16, topRight: 16, bottomLeft: 40, bottomRight: 16))
    }

    /// Edge to edge the page's corners are the window's own where they meet them.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1819"))
    func edgeToEdgeTakesTheWindowsCorners() {
        #expect(atBottomRight.meeting(window, in: window, within: 0) == atBottomRight)
    }

    /// The window's own round is the least of its corners: macOS only ever rounds a corner more near the screen's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1819"))
    func theWindowsOwnRoundIsItsLeast() {
        #expect(atBottomRight.least == 16)
        #expect(WindowCorners(uniform: 16).least == 16)
    }
}
