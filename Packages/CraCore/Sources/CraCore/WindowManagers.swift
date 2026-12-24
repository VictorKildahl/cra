/// The windows a keyboard window manager moves and resizes for Cra.
///
/// Raycast's window management, Rectangle, Magnet and the like take the frontmost app's
/// focused window through accessibility and set its AXPosition and AXSize. They leave alone a
/// window that isn't a standard one: Rectangle refuses sheets and system dialogs. AppKit
/// reports a non-activating panel as a system dialog, and the Little Window is one (it opens
/// over another app's full-screen Space, #186), so Raycast's shortcuts did nothing to it while
/// they moved other browsers' windows (X, 17 Nov 2026). Docked Chromium windows answer as
/// groups inside the window they sit on (DockedWindowAccessibility, #391), so they are never
/// a window manager's target.
public enum WindowManagers {
    public struct Window: Equatable, Sendable {
        public var role: String?
        public var subrole: String?
        /// Whether AXPosition and AXSize are settable.
        public var canMove: Bool
        public var canResize: Bool

        public init(role: String? = "AXWindow", subrole: String?, canMove: Bool, canResize: Bool) {
            self.role = role
            self.subrole = subrole
            self.canMove = canMove
            self.canResize = canResize
        }
    }

    /// Whether a window manager's shortcuts move and resize `window`, the focused window of the
    /// frontmost app: a standard window whose position and size can be set.
    public static func handles(_ window: Window) -> Bool {
        window.role == "AXWindow" && window.subrole == "AXStandardWindow" && window.canMove && window.canResize
    }

    /// Whether a tiling window manager keeps a window of `subrole` in the workspace it opened on, hidden with it when
    /// the user goes to another: AeroSpace 0.20.3 (`isWindowHeuristicOld` in Sources/AppBundle/model/
    /// AxUiElementWindowType.swift, commit 6dde91ba) takes a standard window, a dialog or a floating window; anything
    /// else is a popup it leaves on screen in every workspace. Chrome's and Brave's Picture in Picture windows are
    /// popups there only because AeroSpace knows those apps by bundle id and goes by their window level.
    public static func workspaceHolds(subrole: String?) -> Bool {
        subrole == "AXStandardWindow" || subrole == "AXDialog" || subrole == "AXFloatingWindow"
    }

    /// Whether yabai takes a window of `role` and `subrole` for a window and sets its opacity (`window_opacity`,
    /// `normal_window_opacity`) through the window server: yabai 7.1.25 (`window_is_real` in src/window.c) takes a
    /// standard window, a floating window or a dialog, and drops an AXUnknown one as soon as it sees it
    /// (`window_manager_create_and_add_window`).
    public static func yabaiSetsOpacity(role: String?, subrole: String?) -> Bool {
        role == "AXWindow" && workspaceHolds(subrole: subrole)
    }

    /// Whether a window is one Cra keeps on screen but never seen: Chrome's window for a page's DevTools once Cra has
    /// its frontend, a profile's page window, an extension's blank window (alpha 0, ignoring the mouse, docked on no
    /// window). Window managers leave it out: it answers `unseenSubrole`. A window only fading in takes the mouse.
    public static func keepsOutOfSight(alpha: Double, ignoresMouse: Bool, docked: Bool) -> Bool {
        alpha == 0 && ignoresMouse && !docked
    }

    /// What such a window answers as its AXSubrole. yabai set the DevTools window, an AXDialog, to its 0.90 opacity
    /// and the empty Chrome window showed behind Cra's (#1008); AeroSpace keeps an AXUnknown window in no workspace.
    public static let unseenSubrole = "AXUnknown"

    /// Whether yabai tiles a root, normal-level, movable window of `role` and `subrole` (`window_is_standard` in
    /// src/window.c, `window_manager_create_and_add_window` in src/window_manager.c): only `AXStandardWindow` is
    /// tiled unless a rule overrides it; `AXDialog` is still a real window (`yabaiSetsOpacity`) that yabai floats.
    public static func yabaiTiles(role: String?, subrole: String?) -> Bool {
        role == "AXWindow" && subrole == "AXStandardWindow"
    }

    /// What the browser window answers as its AXSubrole, given AppKit's. AppKit calls every minimized window a dialog
    /// (macOS 26.7, with or without a title bar), and a program that brings back an app's minimized windows may look for
    /// standard ones only. Arc's stays a standard window in the Dock (#2576, a reporter's dump), and so does Cra's.
    /// Nothing tiles it there: yabai and AeroSpace go by AXMinimized.
    public static func browserWindowSubrole(appKit: String?, minimized: Bool) -> String? {
        minimized ? "AXStandardWindow" : appKit
    }

    /// What Cra's fixed-size Settings window answers as its AXSubrole (#1956): larger than yabai's 500×500
    /// undersized threshold, so AppKit's default AXStandardWindow made yabai tile it into a BSP slot. Answering
    /// AXDialog lets yabai auto-float it while keeping it a real window and holding it in AeroSpace's workspace.
    public static let settingsSubrole = "AXDialog"
}
