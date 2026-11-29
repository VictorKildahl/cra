import CoreGraphics

/// The titled window Cra puts around an extension's popup (Arc's BrowserExtensionWindow, #701): the
/// popup's page sits `border` inside the window's sides and bottom, so the window's own border line
/// shows around it, and the page's bottom corners are rounded to follow the window's.
public enum ExtensionPopupFrame {
    public static let border: CGFloat = 1

    /// Arc's title bar, from the window's top to the page: 34 pt (giladgd's screenshot, #944). AppKit's own
    /// is 28 (32 on macOS 26), which Cra used until 0.1.59.
    public static let titleBarHeight: CGFloat = 34
    /// Arc's traffic lights in it: 14 pt circles 23 pt apart, in the title bar's middle. AppKit draws
    /// 12–13 pt ones 20 pt apart in a title bar this small.
    public static let lightDiameter: CGFloat = 14
    /// The centre of light `index` (0 close, 1 minimize, 2 zoom), from the window's top left.
    public static func lightCentre(_ index: Int) -> CGPoint {
        CGPoint(x: 18 + 23 * CGFloat(index), y: titleBarHeight / 2)
    }

    /// The page's corner radius inside a window whose corners macOS rounds by `windowRadius`.
    public static func pageCornerRadius(windowRadius: CGFloat) -> CGFloat {
        max(0, windowRadius - border)
    }

    /// What of Chrome's popup shows: `page` with its two bottom corners rounded by `radius` and its top ones
    /// square (they meet the title bar). `bottomAtMinY` says which edge is the bottom in the layer's coordinates.
    public static func pageOutline(_ page: CGRect, radius: CGFloat, bottomAtMinY: Bool) -> CGPath {
        let r = max(0, min(radius, page.width / 2, page.height / 2))
        let bottom = bottomAtMinY ? page.minY : page.maxY
        let top = bottomAtMinY ? page.maxY : page.minY
        let path = CGMutablePath()
        path.move(to: CGPoint(x: page.minX, y: top))
        path.addArc(tangent1End: CGPoint(x: page.minX, y: bottom), tangent2End: CGPoint(x: page.maxX, y: bottom), radius: r)
        path.addArc(tangent1End: CGPoint(x: page.maxX, y: bottom), tangent2End: CGPoint(x: page.maxX, y: top), radius: r)
        path.addLine(to: CGPoint(x: page.maxX, y: top))
        path.closeSubpath()
        return path
    }
}
