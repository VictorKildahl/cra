import Foundation

/// What a click does on a folder's row (Arc: a click opens or closes it). Cra adds a double-click on
/// the name to rename it, as a double-click renames a tab (asked on X, 27 Nov 2026); the menus' Rename
/// stays. The space header was such a row too, until Arc 1.176.0 showed that a double-click there only
/// folds and unfolds, and that one click renames a space with nothing pinned (SpaceHeaderLook).
///
/// The first click of a double-click has already toggled, and waiting out the double-click interval
/// made every click feel slow (a 0.2 s wait was tried and dropped, 27 Nov), so the second click puts
/// back what the first changed and opens the name field.
///
/// Folders lost double-click-to-rename in 0.1.18: clicking one fast to open and close it started a
/// rename. Here only the name renames; the folder's glyph keeps toggling however fast the clicks come.
public enum ToggleRowClick: Equatable, Sendable {
    case toggle
    /// Rename; `undoToggle` when the first click of the pair toggled.
    case rename(undoToggle: Bool)

    /// `clickCount` is AppKit's on the release (2 for the second click of a double-click). `onName`:
    /// the click is past the row's icon (the name and the row after it). `firstClickToggled`: this
    /// row's previous click opened or closed it.
    ///
    /// `sincePreviousClick` and `renameWindow` (folders, Discussion #1087): a double-click whose clicks came further
    /// apart than the window is two clicks, so a folder opened and closed with two clicks on its name doesn't start
    /// a rename. AppKit counts a double-click over the Mac's whole double-click time (0.5 s unless changed).
    public static func action(clickCount: Int, onName: Bool, firstClickToggled: Bool,
                              sincePreviousClick: TimeInterval? = nil, renameWindow: TimeInterval? = nil) -> ToggleRowClick {
        guard clickCount == 2, onName else { return .toggle }
        if let gap = sincePreviousClick, let window = renameWindow, gap > window { return .toggle }
        return .rename(undoToggle: firstClickToggled)
    }

    /// How close a folder's name's two clicks must come to rename it: 0.25 s, or the Mac's double-click time if
    /// that's shorter (#1087).
    public static func renameWindow(system: TimeInterval) -> TimeInterval { min(0.25, system) }
}
