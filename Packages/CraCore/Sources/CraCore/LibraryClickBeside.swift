import Foundation

/// Settings ▸ Tabs ▸ "Click beside the Library closes it" (`AppSettings.libraryClickBesideCloses`), Cra's own, not in
/// Arc, and off by default. With the Library open, Arc 1.176.0 ignores a click on the page beside it: only the
/// Library's back arrow or Esc leaves. On, a left click on that page leaves the Library the way the back arrow does
/// (`MainWindowController.leaveLibrary`) and goes no further, so the page gets the keys and a link under the pointer
/// doesn't open.
public enum LibraryClickBeside {
    /// Where a press landed in the browser window.
    public enum Place: Equatable, Sendable {
        /// A page shown beside the Library: its own views, not its toolbar or the window's margin round it.
        case page
        /// The Library itself.
        case library
        /// Anything else: the toolbar, the margin, the window's buttons.
        case elsewhere
    }

    public enum Button: Equatable, Sendable {
        case left
        case right
        /// A middle or side button.
        case other
    }

    /// Whether a press leaves the Library: a left press on the page, with the setting on and the Library open or on its
    /// way in (what its back arrow leaves). ⌃ makes a left press the Mac's right click, which opens the page's menu as
    /// before. A sheet, a dialog, a popover or a panel over the window takes the press to close itself; AppKit's menus
    /// keep that press themselves. An open command bar takes it too, as in Arc, where a press that closes an overlay
    /// closes only that overlay. The press that brings Cra forward from behind another app only does that (`PageFirstClick`).
    public static func leaves(setting: Bool, libraryOpen: Bool, button: Button, control: Bool, place: Place,
                              sheetOrMenuOpen: Bool, commandBarOpen: Bool, broughtCraForward: Bool) -> Bool {
        setting && libraryOpen && button == .left && !control && place == .page && !sheetOrMenuOpen && !commandBarOpen
            && !broughtCraForward
    }

    /// The events after a press that left the Library, which go no further either: its drags and its release, and the
    /// second press of a double-click on it. The page would take a release with no press, or a link's click, from them.
    public struct Kept: Equatable, Sendable {
        private var lastPressKept = false
        private var buttonDown = false

        public init() {}

        /// A left press: whether the window keeps it from the page. `leaves`: what `leaves(…)` says of it.
        /// `repeatsClick`: AppKit counts it as the second press of a double-click, or a later one.
        public mutating func keepsPress(leaves: Bool, repeatsClick: Bool) -> Bool {
            let keep = leaves || (repeatsClick && lastPressKept)
            lastPressKept = keep
            buttonDown = keep
            return keep
        }

        /// A left drag or release: kept while its press was. The release ends it.
        public mutating func keepsFollowUp(release: Bool) -> Bool {
            defer { if release { buttonDown = false } }
            return buttonDown
        }
    }
}
