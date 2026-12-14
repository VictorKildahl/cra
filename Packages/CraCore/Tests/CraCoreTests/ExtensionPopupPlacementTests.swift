import CoreGraphics
import CraCore
import Testing

/// How long Cra watches for an extension popup to frame it (1Password's popup after it unlocks, 5 Dec 2026).
struct ExtensionPopupPlacementTests {
    @Test func anActionWithoutAPopupPageStopsTheWatchSoon() {
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 0, pageLoading: false))
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 2.9, pageLoading: false))
        #expect(!ExtensionPopupPlacement.keepsLooking(elapsed: 3, pageLoading: false))
    }

    @Test func aPopupWhosePageStillLoadsIsWaitedFor() {
        // 1Password's popup, opened as its app unlocked, showed about 4 s later: unframed under the old 3 s.
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 4, pageLoading: true))
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 29, pageLoading: true))
        #expect(!ExtensionPopupPlacement.keepsLooking(elapsed: 30, pageLoading: true))
    }

    /// A full-screen window with the sidebar and the toolbar hidden: the page card reaches the window's top edge, and
    /// the popup's anchor (the card's top right) sits on it. A rect leaves its top and right edges out, so the window
    /// "didn't hold" its own anchor and the popup a shortcut opened stayed unframed (GitHub #1582, mareszhar).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1582"))
    func aWindowHoldsAnAnchorOnItsEdge() {
        let fullScreen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        #expect(!fullScreen.contains(CGPoint(x: 1720, y: 1117)), "why: CGRect.contains leaves the top edge out")
        #expect(ExtensionPopupPlacement.window(fullScreen, holds: CGPoint(x: 1720, y: 1117)), "the card's top right, full screen")
        #expect(ExtensionPopupPlacement.window(fullScreen, holds: CGPoint(x: 1728, y: 1117)), "the corner")
        #expect(ExtensionPopupPlacement.window(fullScreen, holds: CGPoint(x: 1000, y: 1061)), "under a toolbar, as before")
        // An external display left of the built-in one: negative x, and its own top edge.
        let external = CGRect(x: -1680, y: 67, width: 1680, height: 1050)
        #expect(ExtensionPopupPlacement.window(external, holds: CGPoint(x: -8, y: 1117)))
        #expect(!ExtensionPopupPlacement.window(external, holds: CGPoint(x: 1720, y: 1117)), "another window's anchor")
        #expect(!ExtensionPopupPlacement.window(fullScreen, holds: CGPoint(x: 1720, y: 1118)), "above the window")
    }
}
