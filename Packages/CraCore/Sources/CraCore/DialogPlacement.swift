import CoreGraphics

/// Where a small app window such as Check for Updates… opens: centred over the browser window in use, then pulled
/// onto that display's visible frame so no part of it lands under the menu bar, the Dock or off the screen.
public enum DialogPlacement {
    /// `size` centred over `parent`, shrunk to fit `visible` and kept inside it.
    public static func centre(_ size: CGSize, over parent: CGRect, within visible: CGRect) -> CGRect {
        let w = min(size.width, visible.width), h = min(size.height, visible.height)
        let x = min(max(visible.minX, parent.midX - w / 2), visible.maxX - w)
        let y = min(max(visible.minY, parent.midY - h / 2), visible.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
