import CoreGraphics

/// Which part of a page's picture on screen Cra copies, and how large (GitHub #2230): the few points its toolbar takes
/// its colour from, and the switcher's thumbnail at its own size. Reading these used to take two full-size screenshots
/// of the page after every load. Rectangles are whole points from the page's top-left, as the engine copies them.
public enum PagePicture {
    public struct Copy: Equatable, Sendable {
        public var rect: CGRect
        /// The image's size in pixels; zero: the screen's own pixels.
        public var pixels: CGSize
        public init(rect: CGRect, pixels: CGSize) {
            self.rect = rect
            self.pixels = pixels
        }
    }

    /// The patch the toolbar's colour comes from (ToolbarSample): the page's top-right corner, left of a classic scroll
    /// bar. Nil for a page too small to hold it.
    public static func toolbarCorner(page: CGSize, scrollbarWidth: Double = 0) -> Copy? {
        let right = page.width.rounded(.down) - max(0, scrollbarWidth).rounded(.up)
        guard right >= ToolbarSample.width, page.height >= ToolbarSample.height else { return nil }
        return Copy(rect: CGRect(x: right - ToolbarSample.width, y: 0, width: ToolbarSample.width, height: ToolbarSample.height), pixels: .zero)
    }

    /// The whole page, small: whether its first frame has come (ToolbarSample.onlyCanvas).
    public static func overview(page: CGSize) -> Copy? {
        guard page.width >= 1, page.height >= 1 else { return nil }
        return Copy(rect: CGRect(x: 0, y: 0, width: page.width.rounded(.down), height: page.height.rounded(.down)),
                    pixels: CGSize(width: 160, height: 100))
    }

    /// The switcher's thumbnail: the page's top at `aspect` (width to height), centred across, at most `limit` pixels
    /// each way and never larger than the screen shows it at `scale` pixels per point.
    public static func thumbnail(page: CGSize, scale: Double, aspect: Double, limit: CGSize) -> Copy? {
        guard aspect > 0, scale > 0, page.width >= 1, page.height >= 1 else { return nil }
        let width = min(page.width, page.height * aspect).rounded(.down)
        let height = min(page.height, width / aspect).rounded(.down)
        let out = min(width * scale, limit.width, limit.height * aspect)
        let pixels = CGSize(width: out.rounded(), height: (out / aspect).rounded())
        guard width >= 1, height >= 1, pixels.width >= 1, pixels.height >= 1 else { return nil }
        return Copy(rect: CGRect(x: ((page.width - width) / 2).rounded(.down), y: 0, width: width, height: height), pixels: pixels)
    }
}
