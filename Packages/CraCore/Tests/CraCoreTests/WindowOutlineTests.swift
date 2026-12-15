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
