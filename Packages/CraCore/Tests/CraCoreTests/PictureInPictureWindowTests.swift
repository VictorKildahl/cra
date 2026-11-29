import CraCore
import Testing

/// Arc's Picture in Picture came along to the next AeroSpace workspace; Cra's stayed on the one it opened on, because
/// AeroSpace keeps a standard window in its workspace (live, 29 Nov 2026).
struct PictureInPictureWindowTests {
    func answer(_ appKit: String?, _ className: String, floating: Bool = true, hasParent: Bool = false) -> String? {
        PictureInPictureWindow.subrole(appKit: appKit, className: className, floating: floating, hasParent: hasParent)
    }

    /// Chromium's floating top-level window, the video's or the Document one, is no window a tiling window manager
    /// keeps in a workspace.
    @Test func pictureInPictureIsNoWindowATilingManagerKeepsInAWorkspace() {
        let pip = answer("AXStandardWindow", "NativeWidgetMacNSWindow")
        #expect(pip == "AXSystemFloatingWindow")
        #expect(!WindowManagers.workspaceHolds(subrole: pip))
    }

    /// Every other window answers as AppKit does: Chromium's ordinary windows, its child windows (bubbles, menus, the
    /// docked page), and Cra's own floating panels.
    @Test func otherWindowsAnswerAsBefore() {
        #expect(answer("AXStandardWindow", "NativeWidgetMacNSWindow", floating: false) == "AXStandardWindow")
        #expect(answer("AXStandardWindow", "NativeWidgetMacNSWindow", hasParent: true) == "AXStandardWindow")
        #expect(answer("AXDialog", "NativeWidgetMacNSWindow", floating: false) == "AXDialog")
        #expect(answer("AXStandardWindow", "Cra.CraWindow", floating: true) == "AXStandardWindow")
        #expect(answer("AXSystemDialog", "Cra.ExtensionPopupWindow", floating: true) == "AXSystemDialog")
        #expect(WindowManagers.workspaceHolds(subrole: answer("AXStandardWindow", "Cra.CraWindow", floating: false)))
    }

    /// AeroSpace's rule: standard windows, dialogs and floating windows stay in their workspace; anything else is a
    /// popup it leaves on screen.
    @Test func whatATilingManagerKeepsInAWorkspace() {
        for kept in ["AXStandardWindow", "AXDialog", "AXFloatingWindow"] { #expect(WindowManagers.workspaceHolds(subrole: kept)) }
        for popup in ["AXSystemFloatingWindow", "AXSystemDialog", "AXUnknown", nil] { #expect(!WindowManagers.workspaceHolds(subrole: popup)) }
    }
}
