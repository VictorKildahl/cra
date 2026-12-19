import CraCore
import CoreGraphics
import Testing

/// #1693: Mission Control's blue outline ran 35-70 px outside a Cra window (0.1.71, macOS 27.3), as the window the shadow
/// was drawn in is attached to the browser window and reaches past it.
struct WindowOutlineTests {
    private let window = CGRect(x: 100, y: 200, width: 1400, height: 900)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1693"))
    func anAttachedShadowWindowGrowsTheOutline() {
        let outline = WindowOutline(window: window, attached: [DrawnShadowLook.active.frame(around: window)])
        #expect(!outline.hugs)
        #expect(outline.left == 56 && outline.right == 56 && outline.top == 38 && outline.bottom == 74)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1693"))
    func windowsAttachedInsideLeaveTheOutlineOnTheWindow() {
        // The page's own windows sit inside; one with no size yet, anywhere, adds nothing.
        #expect(WindowOutline(window: window, attached: []).hugs)
        #expect(WindowOutline(window: window, attached: [window, window.insetBy(dx: 8, dy: 8), .zero]).hugs)
    }
}

/// #1693 on macOS 26: the drawn shadow's window is kept under the browser window by Cra instead of attached to it, so
/// Mission Control's outline is the window's own.
struct DrawnShadowPlacementTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1693"))
    func theShadowGoesUnderAWindowShownOnTheSpaceInFront() {
        #expect(DrawnShadowPlacement.of(windowShown: true, minimized: false, windowOnSpaceInFront: true, shadowOnSpaceInFront: true) == .under)
        // Ordered in on the Space in front, as the window comes back to it.
        #expect(DrawnShadowPlacement.of(windowShown: true, minimized: false, windowOnSpaceInFront: true, shadowOnSpaceInFront: false) == .under)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1693"))
    func noShadowIsLeftWithoutItsWindow() {
        // Closed, put away, ordered out, or in the Dock: an attached window went with it; this one has to be taken out.
        #expect(DrawnShadowPlacement.of(windowShown: false, minimized: false, windowOnSpaceInFront: true, shadowOnSpaceInFront: true) == .out)
        #expect(DrawnShadowPlacement.of(windowShown: true, minimized: true, windowOnSpaceInFront: false, shadowOnSpaceInFront: true) == .out)
        // The window was moved to another Space in Mission Control: its shadow stayed on this one, alone.
        #expect(DrawnShadowPlacement.of(windowShown: true, minimized: false, windowOnSpaceInFront: false, shadowOnSpaceInFront: true) == .out)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1693"))
    func aShadowOnAnotherSpaceWithItsWindowStays() {
        // Swiped to another Space: both slid away together and slide back together.
        #expect(DrawnShadowPlacement.of(windowShown: true, minimized: false, windowOnSpaceInFront: false, shadowOnSpaceInFront: false) == .stays)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1693"))
    func onlyADragAttachesTheShadow() {
        #expect(DrawnShadowPlacement.attachedWhileDragging(true))
        #expect(!DrawnShadowPlacement.attachedWhileDragging(false))
        // Attached, it would count in the outline as it did in 0.1.71.
        let window = CGRect(x: 0, y: 0, width: 1000, height: 700)
        #expect(WindowOutline(window: window, attached: []).hugs)
    }

    @Test func theShadowMatchesTheWindowsSubLevel() {
        // yabai lowers tiled windows to sub-level -20 while the unmanaged shadow panel starts at 0.
        #expect(DrawnShadowPlacement.targetSubLevel(owner: -20, shadow: 0) == -20)
        // Floating the window back to 0 brings the shadow back with it.
        #expect(DrawnShadowPlacement.targetSubLevel(owner: 0, shadow: -20) == 0)
        // Already matched: no WindowServer call needed.
        #expect(DrawnShadowPlacement.targetSubLevel(owner: -20, shadow: -20) == nil)
        #expect(DrawnShadowPlacement.targetSubLevel(owner: 0, shadow: 0) == nil)
    }
}
