import CoreGraphics

/// Where Arc's toast (ShinyToast in the app) sits: 8 pt below the top of the page and 9 pt in from its right
/// edge (Arc 1.171, 2 Nov 2026). Beside the Library the page keeps its width and runs past the window's right
/// edge (LibraryWidth.page, #340); there the toast keeps 9 pt in from the window's edge, where the page shows,
/// as Arc 1.176's toast ends inside the window after a Restore in Library ▸ Archived Tabs. Placed from the
/// page's own edge, it hung about 70 pt past the window. Frames are AppKit's (y up), in window coordinates.
///
/// A toast measures its whole text, so a long one (a long space name in "Tab restored to <space>.", a long host in
/// "Still waiting for <host> to respond") could be wider than the window and start past its left edge (#1129). It is
/// cut to start no nearer than 9 pt to the window's left edge, and its text ends in "…". A toast that fits keeps its
/// size and place.
public enum ToastPlacement {
    public static let topInset: CGFloat = 8
    public static let trailingInset: CGFloat = 9

    /// The toast's frame, `size` big, at the top right of what `window` (the window's bounds) shows of `page`, and no
    /// wider than reaches 9 pt in from the window's left edge.
    public static func frame(size: CGSize, page: CGRect, window: CGRect) -> CGRect {
        let right = min(page.maxX, window.maxX) - trailingInset
        let width = min(size.width, right - window.minX - trailingInset)
        return CGRect(x: right - width, y: min(page.maxY, window.maxY) - topInset - size.height, width: width, height: size.height)
    }

    /// Where a toast hangs from an icon instead (the Safari engine notice under the compass in the address field,
    /// SafariEngineNotice): centred under `anchor`, the icon's box, with a caret on its top edge that points up at it.
    /// Its top is 8 pt into the page, as the top right toast's, or 8 pt under the icon where the icon sits lower than
    /// the page's top (the sidebar's address field). A window too narrow to centre it moves it along to stay 9 pt
    /// inside, and cuts it as `frame` does; the caret keeps to the icon, clear of the pill's corners by `corner`.
    /// `caretX` is the caret's middle from the pill's left edge.
    ///
    /// The pill starts on a whole point, because AppKit moves a window that starts between two whole points down to the
    /// lower one, also on a 2x screen: a pill of an odd width, centred at 481.5, would show at 481 with its caret half a
    /// point off the icon. Started at 481, it is centred to half a point, and its caret is on the icon's middle.
    public static func hanging(size: CGSize, under anchor: CGRect, page: CGRect, window: CGRect,
                               corner: CGFloat, caretHalfWidth: CGFloat) -> (frame: CGRect, caretX: CGFloat) {
        let width = min(size.width, window.width - 2 * trailingInset)
        let centred = (anchor.midX - width / 2).rounded(.down)
        let x = min(max(centred, window.minX + trailingInset), window.maxX - trailingInset - width)
        let top = min(page.maxY, window.maxY, anchor.minY) - topInset
        let edge = corner + caretHalfWidth
        let caretX = min(max(anchor.midX - x, edge), width - edge)
        return (CGRect(x: x, y: top - size.height, width: width, height: size.height), caretX)
    }

    /// The widths the toast's texts keep when the window cuts `cut` points off it: the cut comes off the last text
    /// first (the words after a key cap, "[⌘S] to easily show and hide your Sidebar!"), then off the one before it.
    /// A text that loses any width ends in "…".
    public static func texts(_ widths: [CGFloat], cut: CGFloat) -> [CGFloat] {
        var left = cut
        return widths.reversed().map { width in
            let off = min(width, left)
            left -= off
            return width - off
        }.reversed()
    }
}
