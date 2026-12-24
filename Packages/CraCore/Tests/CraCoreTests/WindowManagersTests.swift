import CraCore
import Testing

/// X, 17 Nov 2026: Raycast's window management shortcuts resized other browsers but not Little
/// Cra, a non-activating panel that AppKit reports as a system dialog.
struct WindowManagersTests {
    @Test func windowManagersHandleStandardWindowsTheyCanMoveAndResize() {
        // The browser window, and a Little Window.
        #expect(WindowManagers.handles(.init(subrole: "AXStandardWindow", canMove: true, canResize: true)))
        // What AppKit says a non-activating panel is, the Little Window before the fix.
        #expect(!WindowManagers.handles(.init(subrole: "AXSystemDialog", canMove: true, canResize: true)))
        #expect(!WindowManagers.handles(.init(subrole: "AXDialog", canMove: true, canResize: true)))
        #expect(!WindowManagers.handles(.init(subrole: "AXFloatingWindow", canMove: true, canResize: true)))
        // A window of a fixed size (the empty Little Window card) is not one to tile.
        #expect(!WindowManagers.handles(.init(subrole: "AXStandardWindow", canMove: true, canResize: false)))
        // A docked page or sidebar window is a group inside its window (#391).
        #expect(!WindowManagers.handles(.init(role: "AXGroup", subrole: nil, canMove: true, canResize: true)))
    }

    /// yabai with `window_opacity on` set the opacity of Chrome's DevTools window, which Cra keeps at alpha 0 once it
    /// has the frontend, through the window server: it answered AXDialog, and the empty Chrome window with its
    /// "about:blank" tab showed at 90 % behind Cra's (#1008). Kept out of sight, it answers AXUnknown, which yabai drops.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1008"))
    func aWindowKeptOutOfSightIsNoWindowForYabai() {
        #expect(WindowManagers.yabaiSetsOpacity(role: "AXWindow", subrole: "AXDialog"), "the DevTools window as AppKit answers it")
        #expect(WindowManagers.yabaiSetsOpacity(role: "AXWindow", subrole: "AXStandardWindow"), "Cra's own window is dimmed as any")
        #expect(WindowManagers.keepsOutOfSight(alpha: 0, ignoresMouse: true, docked: false))
        #expect(!WindowManagers.yabaiSetsOpacity(role: "AXWindow", subrole: WindowManagers.unseenSubrole))
        #expect(!WindowManagers.workspaceHolds(subrole: WindowManagers.unseenSubrole), "nor does AeroSpace place it")
        // A window fading in still takes the mouse; one shown again (Chrome's own DevTools for an extension) is
        // seen; a docked page window is a group inside Cra's window already (#391).
        #expect(!WindowManagers.keepsOutOfSight(alpha: 0, ignoresMouse: false, docked: false))
        #expect(!WindowManagers.keepsOutOfSight(alpha: 1, ignoresMouse: false, docked: false))
        #expect(!WindowManagers.keepsOutOfSight(alpha: 0, ignoresMouse: true, docked: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2576"))
    func theBrowserWindowInTheDockIsStillAStandardWindow() {
        let minimized = WindowManagers.browserWindowSubrole(appKit: "AXDialog", minimized: true)
        #expect(minimized == "AXStandardWindow", "AppKit's answer for any minimized window is AXDialog")
        #expect(WindowManagers.handles(.init(subrole: minimized, canMove: true, canResize: true)))
        #expect(WindowManagers.browserWindowSubrole(appKit: "AXStandardWindow", minimized: false) == "AXStandardWindow")
        #expect(WindowManagers.browserWindowSubrole(appKit: "AXDialog", minimized: false) == "AXDialog", "on screen AppKit's answer stands")
    }

    /// Settings is fixed-size and larger than yabai's 500×500 undersized threshold, so AppKit's default
    /// AXStandardWindow caused yabai to tile it into a BSP slot (#1956). Answering AXDialog lets yabai
    /// auto-float it while keeping it a real window and keeping AeroSpace's workspace placement.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1956"))
    func settingsWindowIsFloatedByYabaiAsADialog() {
        #expect(WindowManagers.yabaiTiles(role: "AXWindow", subrole: "AXStandardWindow"), "AppKit's default subrole gets tiled")
        #expect(!WindowManagers.yabaiTiles(role: "AXWindow", subrole: WindowManagers.settingsSubrole), "yabai floats AXDialog automatically")
        #expect(WindowManagers.yabaiSetsOpacity(role: "AXWindow", subrole: WindowManagers.settingsSubrole), "still tracked as a real window")
        #expect(WindowManagers.workspaceHolds(subrole: WindowManagers.settingsSubrole), "AeroSpace still keeps it on its workspace")
        #expect(!WindowManagers.handles(.init(subrole: WindowManagers.settingsSubrole, canMove: true, canResize: false)))
    }
}
