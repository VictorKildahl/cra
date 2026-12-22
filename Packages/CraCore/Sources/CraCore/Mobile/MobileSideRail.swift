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

    /// The window's rail, if it has one: where the Duo's column stands down one side (`column`) and the
    /// layout is the side column. With App Settings ▸ Duo Layout ▸ Bottom Bar (#1734) there is none: the page
    /// has the full width with the bar along the bottom, as on other iPhones, the column over its side. With Bar
    /// When Closed (#1916) the open screen has the rail and the closed one the bar.
    public static func rail(size: CGSize, safeLeft: CGFloat, safeRight: CGFloat,
                            layout: MobileDuoLayout = .sideColumn) -> Rail? {
        switch layout {
        case .sideColumn: return column(size: size, safeLeft: safeLeft, safeRight: safeRight)
        case .bottomBar: return nil
        case .barWhenClosed:
            guard MobileScreenClass.of(size: size, isPad: false) == .wide else { return nil }
            return column(size: size, safeLeft: safeLeft, safeRight: safeRight)
        }
    }

    /// Where the Duo's status column would take a rail, whichever layout is picked: what decides that the
    /// Duo Layout setting is offered, and that a page gets no side scroll room from the column (#1734).
    public static func column(size: CGSize, safeLeft: CGFloat, safeRight: CGFloat) -> Rail? {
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

    /// Whether the status column's clock and signal take light text. With a rail and no top safe area (the Duo: its
    /// column is the status bar) they stand on the rail, not on the page's top (a black header over a white page has a
    /// light rail beside it), so their ink is the rail's buttons': dark on a light rail, light on a dark or incognito one
    /// (`MobileBottomBar.lightChrome`). nil where the time stands over the page's top (a top safe area), and over the
    /// home or the tab row, where no page stands beside the rail: the app's own rule decides.
    public static func lightStatusText(safeTop: CGFloat, overPage: Bool, pageIsLight: Bool, incognito: Bool) -> Bool? {
        guard safeTop <= 0, overPage else { return nil }
        return !MobileBottomBar.lightChrome(darkMode: false, pageIsLight: pageIsLight, incognito: incognito,
                                            floats: false, overDrawer: false)
    }

    /// The colour under the rail's material, as hex. The bar's material blurs the page under it; the rail has no page
    /// under it, only what lies behind the page (its own background, white under a dark site's box), which made the rail
    /// grey beside a dark page. It stands on the colour the page shows where the bar would read it, so it looks as the
    /// bar would over that page; with nothing read yet, the app's own background.
    public static func baseFill(underBar: String?, darkMode: Bool) -> String {
        underBar ?? (darkMode ? "#000000" : "#FFFFFF")
    }
}

/// App Settings ▸ Duo Layout (#1734, not in Arc Search, which has no Duo): where Cra's buttons go on an iPhone Duo.
/// The side column (#1682) stands beside the camera and status column, and pages are laid out clear of it; the bottom
/// bar gives pages the full width, as on other iPhones, with the column over their side. Only a screen with the Duo's
/// column offers it (`MobileSideRail.column`). Bar When Closed (#1916) takes the column on the open screen,
/// where the page has room beside it, and the bar on the closed one, where the column would cut the page short.
public enum MobileDuoLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case sideColumn, bottomBar, barWhenClosed

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sideColumn: return L10n.tr("Side Column")
        case .bottomBar: return L10n.tr("Bottom Bar")
        case .barWhenClosed: return L10n.tr("Bar When Closed")
        }
    }
}
