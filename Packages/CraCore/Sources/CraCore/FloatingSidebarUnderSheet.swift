import CoreGraphics

/// The floating sidebar while a sheet hangs on its browser window (Delete Live Folder's confirmation, a share warning).
/// Arc's sidebar is part of its window, so the dim macOS lays over a window under a sheet covers it too, and its rows
/// take no clicks until the sheet is answered. Cra's floating sidebar is a panel of its own, which macOS leaves bright
/// and live: a tab could be switched under the question (GitHub #1519, ikoshura). A cover lays the same dim over it.
public enum FloatingSidebarUnderSheet {
    public struct Dim: Equatable {
        /// The grey laid over the sidebar, 0 black to 1 white.
        public let white: Double
        public let alpha: Double
    }

    /// Whether the sidebar gets the cover: a sheet is up and the sidebar sits in its own panel. The docked sidebar is in
    /// the window, under macOS's own dim.
    public static func covers(sheetOpen: Bool, sidebarDetached: Bool) -> Bool { sheetOpen && sidebarDetached }

    /// macOS 26's sheet underlay (NSSheetEffectDimmingView), measured on 11 Dec 2026 over flat black and 50 % grey:
    /// Dark turns them to 0.065 and 0.324, a darkening; Light to 0.476 and 0.668, a pale wash.
    public static func dim(dark: Bool) -> Dim {
        dark ? Dim(white: 0.135, alpha: 0.482) : Dim(white: 0.773, alpha: 0.616)
    }

    /// How long the cover takes to come and go, as the sheet slides in and out.
    public static let fade: Double = 0.2
}
