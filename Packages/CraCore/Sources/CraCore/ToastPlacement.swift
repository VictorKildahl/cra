import CoreGraphics

/// Where Arc's toast (ShinyToast in the app) sits: 8 pt below the top of the page and 9 pt in from its right
/// edge (Arc 1.171, 2 Nov 2026). Beside the Library the page keeps its width and runs past the window's right
/// edge (LibraryWidth.page, #340); there the toast keeps 9 pt in from the window's edge, where the page shows,
/// as Arc 1.176's toast ends inside the window after a Restore in Library ▸ Archived Tabs. Placed from the
/// page's own edge, it hung about 70 pt past the window. Frames are AppKit's (y up), in window coordinates.
public enum ToastPlacement {
    public static let topInset: CGFloat = 8
    public static let trailingInset: CGFloat = 9

    /// The toast's frame, `size` big, at the top right of what `window` (the window's bounds) shows of `page`.
    public static func frame(size: CGSize, page: CGRect, window: CGRect) -> CGRect {
        CGRect(x: min(page.maxX, window.maxX) - trailingInset - size.width,
               y: min(page.maxY, window.maxY) - topInset - size.height, width: size.width, height: size.height)
    }
}
