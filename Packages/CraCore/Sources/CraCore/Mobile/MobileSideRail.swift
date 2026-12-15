import CoreGraphics

/// The iPhone Duo's rail (#1682): where iOS reports the status column as a safe area down one
/// side only, Cra's controls stand in a rail of that width beside it, the whole screen tall, and
/// the page is laid out on the rest. The column's camera, clock and signal then sit at the top
/// of Cra's own rail instead of over the page's buttons and avatar, and the page has its whole
/// height with no bar under it.
///
/// The closed Duo held upright reports its column as an 84 pt right safe area, the open screen as
/// 69 pt. On its side the closed Duo keeps the bottom bar, its buttons clear of the camera
/// (`MobileBottomBar.sideInsets`, #1230): there the column runs beside the bar, not over the page's top.
/// An iPhone has no side safe area upright and the same one on both sides on its side, so it keeps
/// the bottom bar too, as does an iPad.
public enum MobileSideRail {
    public enum Edge: Equatable, Sendable { case left, right }

    /// Which side the rail stands on, and how wide it is.
    public struct Rail: Equatable, Sendable {
        public var edge: Edge
        public var width: CGFloat
        public init(edge: Edge, width: CGFloat) {
            self.edge = edge
            self.width = width
        }
    }

    /// Where the page and the controls go in a window with a rail.
    public struct Frames: Equatable, Sendable {
        /// The rail itself: its side of the window, top to bottom.
        public var rail: CGRect
        /// The page: the rest of the window, top to bottom.
        public var page: CGRect
        public var tabs: CGRect
        /// The pill stood on its end: the same capsule as the bar's, upright.
        public var pill: CGRect
        public var menu: CGRect
    }

    /// A one-sided column narrower than this is not the Duo's: no rail.
    public static let minimumWidth: CGFloat = 44
    /// The gap between the rail's buttons.
    public static let buttonGap: CGFloat = 14

    /// The window's rail, if it has one.
    public static func rail(size: CGSize, safeLeft: CGFloat, safeRight: CGFloat) -> Rail? {
        // One side only: an iPhone on its side has the Dynamic Island's band on both.
        guard min(safeLeft, safeRight) == 0, max(safeLeft, safeRight) >= minimumWidth else { return nil }
        // The closed Duo on its side keeps its bar (#1230).
        if size.width > size.height, min(size.width, size.height) < MobileScreenClass.wideShortSide { return nil }
        return safeRight > 0 ? Rail(edge: .right, width: safeRight) : Rail(edge: .left, width: safeLeft)
    }

    /// The rail's frames: the buttons stacked down the middle of the rail, tabs, pill, then menu,
    /// the menu where the bar has it, above the home indicator, so a thumb finds them where it
    /// did on the bar.
    public static func frames(in size: CGSize, rail: Rail, safeBottom: CGFloat) -> Frames {
        let width = min(rail.width, size.width)
        let railFrame = CGRect(x: rail.edge == .right ? size.width - width : 0, y: 0, width: width, height: size.height)
        let page = CGRect(x: rail.edge == .right ? 0 : width, y: 0, width: size.width - width, height: size.height)
        let side = MobileBottomBar.sideButtonDiameter
        let pillSize = CGSize(width: MobileBottomBar.pillSize.height, height: MobileBottomBar.pillSize.width)
        // The menu's centre is where the bar's is: its controls' line above the home indicator.
        let menuCenterY = size.height - safeBottom - MobileBottomBar.height + MobileBottomBar.controlsCenterY
        func centred(_ size: CGSize, top: CGFloat) -> CGRect {
            CGRect(x: railFrame.midX - size.width / 2, y: top, width: size.width, height: size.height)
        }
        let menu = centred(CGSize(width: side, height: side), top: menuCenterY - side / 2)
        let pill = centred(pillSize, top: menu.minY - buttonGap - pillSize.height)
        let tabs = centred(CGSize(width: side, height: side), top: pill.minY - buttonGap - side)
        return Frames(rail: railFrame, page: page, tabs: tabs, pill: pill, menu: menu)
    }
}
