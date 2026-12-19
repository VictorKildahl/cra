import CraCore
import Testing

/// The hidden sidebar's edge under the Dock's bar (GitHub #1528).
struct FloatingSidebarCoverTests {
    /// A stack of window numbers, topmost first, as the window server would answer at one point.
    private func cover(_ stack: [Int], through: Set<Int>) -> Int {
        FloatingSidebarCover.cover(top: stack.first ?? 0,
                                   below: { n in stack.firstIndex(of: n).flatMap { $0 + 1 < stack.count ? stack[$0 + 1] : 0 } ?? 0 },
                                   seesThrough: { through.contains($0) })
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1528"))
    func theDocksBarLetsTheEdgeBelowDecide() {
        let browser = 10, dock = 20, other = 30
        #expect(cover([browser], through: [dock]) == browser, "nothing over the edge")
        #expect(cover([dock, browser], through: [dock]) == browser, "the Dock's bar over the edge: the browser window decides")
        #expect(cover([dock, other, browser], through: [dock]) == other, "another app's window under the Dock still covers it")
        #expect(cover([other, browser], through: [dock]) == other, "another app's window over the edge covers it (#82)")
        #expect(cover([dock], through: [dock]) == 0, "nothing under the Dock: no window")
        #expect(FloatingSidebarCover.cover(top: dock, below: { _ in dock }, seesThrough: { _ in true }, limit: 4) == dock,
                "a stack that never ends stops")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1528"))
    func onlyTheDocksBarIsSeenThrough() {
        #expect(FloatingSidebarCover.seesThrough(ownedByDock: true, layer: 20))
        #expect(!FloatingSidebarCover.seesThrough(ownedByDock: true, layer: 18), "Mission Control and Launchpad still cover the edge")
        #expect(!FloatingSidebarCover.seesThrough(ownedByDock: true, layer: Int(Int32.min) + 24), "the desktop picture")
        #expect(!FloatingSidebarCover.seesThrough(ownedByDock: false, layer: 20), "another app's window on the Dock's layer")
    }
}

/// In full screen, another app's edge trigger over the strip (GitHub #2001).
struct FloatingSidebarCoverFullScreenTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2001"))
    func inFullScreenAnotherAppsFloatingWindowLetsTheEdgeDecide() {
        // The reporter's list at the screen's left edge: OpenShelf's 12 pt strip, layer 3, over Cra's full-screen window.
        #expect(FloatingSidebarCover.seesThroughInFullScreen(ownedByDock: false, layer: 3), "a shelf app's edge trigger")
        #expect(FloatingSidebarCover.seesThroughInFullScreen(ownedByDock: false, layer: 25), "a menu bar app's overlay")
        #expect(!FloatingSidebarCover.seesThroughInFullScreen(ownedByDock: false, layer: 0), "a normal window still covers")
        #expect(!FloatingSidebarCover.seesThroughInFullScreen(ownedByDock: true, layer: 18), "Mission Control still covers")
        #expect(FloatingSidebarCover.seesThroughInFullScreen(ownedByDock: true, layer: 20), "the Dock's bar, as in a window")
    }
}
