import CraCore
import Testing

struct PageContextMenuActivationTests {
    /// Right-clicking a Little Window on another monitor while the main window is key left the main window's tab
    /// active in Chrome's shared TabStripModel, so Reload (`IDC_RELOAD`) reloaded the main window instead (#1979).
    /// A right-click on any visible page activates that page first, whether Cra was already active or behind another app.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1979"))
    func rightClickOnPageActivatesItBeforeContextMenu() {
        #expect(PageContextMenuActivation.isContextMenuPress(button: .right, controlHeld: false))
        #expect(PageContextMenuActivation.isContextMenuPress(button: .right, controlHeld: true))
        #expect(PageContextMenuActivation.activatesPage(button: .right, controlHeld: false,
                                                        broughtCraForward: false, hitsPage: true,
                                                        windowCanBecomeKey: true),
                "right-clicking a Little Window or inactive browser window must activate its page before Reload")
        #expect(PageContextMenuActivation.activatesPage(button: .right, controlHeld: false,
                                                        broughtCraForward: true, hitsPage: true,
                                                        windowCanBecomeKey: true),
                "a right-click opens the context menu even from behind another app")
    }

    /// Control-left-click opens the context menu on macOS and in Chromium, so it activates the page inside Cra; from
    /// behind another app `PageFirstClick` absorbs the activating left-click (#947), so it must not activate early.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1979"))
    func controlClickActivatesPageInsideCraOnly() {
        #expect(PageContextMenuActivation.isContextMenuPress(button: .left, controlHeld: true))
        #expect(PageContextMenuActivation.activatesPage(button: .left, controlHeld: true,
                                                        broughtCraForward: false, hitsPage: true,
                                                        windowCanBecomeKey: true),
                "Control-click inside Cra opens the context menu and must activate the page")
        #expect(!PageContextMenuActivation.activatesPage(button: .left, controlHeld: true,
                                                         broughtCraForward: true, hitsPage: true,
                                                         windowCanBecomeKey: true),
                "a left-click that brought Cra forward from behind another app stays absorbed (#947)")
    }

    /// Plain left-clicks, other mouse buttons, clicks outside the page (toolbar, sidebar, docked DevTools) and
    /// non-keyable windows (parked Peeks) are left alone.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1979"))
    func nonContextMenuAndNonPagePressesDoNotActivate() {
        #expect(!PageContextMenuActivation.isContextMenuPress(button: .left, controlHeld: false))
        #expect(!PageContextMenuActivation.isContextMenuPress(button: .other, controlHeld: false))
        #expect(!PageContextMenuActivation.isContextMenuPress(button: .other, controlHeld: true))
        #expect(!PageContextMenuActivation.activatesPage(button: .left, controlHeld: false,
                                                         broughtCraForward: false, hitsPage: true,
                                                         windowCanBecomeKey: true))
        #expect(!PageContextMenuActivation.activatesPage(button: .other, controlHeld: false,
                                                         broughtCraForward: false, hitsPage: true,
                                                         windowCanBecomeKey: true))
        #expect(!PageContextMenuActivation.activatesPage(button: .right, controlHeld: false,
                                                         broughtCraForward: false, hitsPage: false,
                                                         windowCanBecomeKey: true),
                "a right-click on the toolbar, sidebar or docked DevTools must not steal focus to the page")
        #expect(!PageContextMenuActivation.activatesPage(button: .right, controlHeld: false,
                                                         broughtCraForward: false, hitsPage: true,
                                                         windowCanBecomeKey: false),
                "a parked Peek cannot become key")
    }
}
