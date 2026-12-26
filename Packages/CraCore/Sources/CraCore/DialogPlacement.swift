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

/// Where such a window's middle stays while its content changes size (the updater's offer adds the release notes column,
/// the download takes it away): AppKit keeps a corner instead, which walked the window off the middle of the browser
/// window. Opening it sets the middle, and a drag moves it.
public struct KeptMiddle: Equatable, Sendable {
    public private(set) var middle: CGPoint?
    private var size = CGSize.zero

    public init() {}

    public mutating func opened(at frame: CGRect) {
        middle = CGPoint(x: frame.midX, y: frame.midY)
        size = frame.size
    }

    /// The window moved. A new size can move it too: that isn't a drag.
    public mutating func moved(to frame: CGRect) {
        guard middle != nil, frame.size == size else { return }
        middle = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// The window has a new size: where it goes to keep its middle, on the screen. Nil before it opened.
    public mutating func resized(to size: CGSize, within visible: CGRect) -> CGPoint? {
        guard let middle else { return nil }
        self.size = size
        return DialogPlacement.centre(size, over: CGRect(origin: middle, size: .zero), within: visible).origin
    }
}
