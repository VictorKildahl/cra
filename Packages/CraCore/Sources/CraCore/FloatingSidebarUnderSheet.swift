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

    /// Whether a sheet coming up on the window sends the floating sidebar away. Arc's slides away under Quit's sheet
    /// (⌘Q, the reporter's capture on GitHub #1841) and the scrim covers the window; a question asked from the sidebar
    /// itself (Delete Live Folder) keeps it out under the dim (#1519). So does a blank window with no tab, which holds the
    /// sidebar open (`SidebarPresentation.heldOpen`): Arc's stays out there whatever the sheet (GitHub #1977, ikoshura).
    public static func hidesSidebar(askedFromSidebar: Bool, heldOpen: Bool = false) -> Bool { !askedFromSidebar && !heldOpen }

    /// macOS 26's sheet underlay (NSSheetEffectDimmingView), measured on 11 Dec 2026 over flat black and 50 % grey:
    /// Dark turns them to 0.065 and 0.324, a darkening; Light to 0.476 and 0.668, a pale wash.
    public static func dim(dark: Bool) -> Dim {
        dark ? Dim(white: 0.135, alpha: 0.482) : Dim(white: 0.773, alpha: 0.616)
    }

    /// The grey the sidebar's outline takes while the cover is up (#1841, ikoshura). The outline is the panel layer's border,
    /// which Core Animation draws over every sublayer, the cover included, so it stayed white and bright under the dim.
    /// White seen through the dim is `1 · (1 − alpha) + white · alpha`; a border of that grey with the outline's own
    /// alpha, drawn over the cover, looks the same as the white outline under it, whatever the sidebar shows there.
    public static func dimmedEdgeWhite(dark: Bool) -> Double {
        let dim = dim(dark: dark)
        return (1 - dim.alpha) + dim.white * dim.alpha
    }

    /// How long the cover takes to come and go, as the sheet slides in and out.
    public static let fade: Double = 0.2
}

/// A sheet that knows whether the floating sidebar asked for it (the app's DialogPanel): that one keeps the sidebar out
/// under the dim (#1519), any other sends it away (#1841).
@MainActor public protocol SidebarAskedSheet: AnyObject {
    var askedFromSidebar: Bool { get }
}

/// The sheet a dialog is hanging on its window at this moment. AppKit posts willBeginSheet before it sets the window's
/// attachedSheet, and the run loop's next turn came only once the sheet had slid in, so the floating sidebar waited out
/// that whole slide before it went; Arc's goes as the sheet starts (GitHub #1841, ikoshura's captures). With this the
/// sidebar knows at willBeginSheet which of Cra's dialogs is coming.
@MainActor public enum SheetBeginning {
    public private(set) static weak var current: (any SidebarAskedSheet)?

    /// Runs `begin` (the dialog's beginSheet) with `sheet` as the one coming.
    public static func hanging(_ sheet: any SidebarAskedSheet, _ begin: () -> Void) {
        current = sheet
        defer { current = nil }
        begin()
    }

    /// Whether the sheet coming up was asked from the sidebar, as far as willBeginSheet can tell: the dialog being hung
    /// says so; nil for a sheet hung some other way (an NSAlert, a save panel), which the window's attachedSheet answers a
    /// turn later, as before.
    public static var askedFromSidebar: Bool? { current?.askedFromSidebar }
}
