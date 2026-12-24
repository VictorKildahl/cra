import CoreGraphics
import Foundation

/// What one space's cell in the sidebar's dock draws (Arc: SidebarDockIconType).
public enum SpaceDockMark: Equatable, Sendable {
    case emoji(String)
    case symbol(String)
    case image(Data)
    /// A filled circle this many points across.
    case dot(diameter: CGFloat)
}

/// The row of space icons between the Library and + buttons at the bottom of the sidebar.
///
/// Arc 1.171, 5 to 22 spaces (31 Oct 2026): every space gets an equal share of the room between
/// the buttons (217 pt in a 300 pt sidebar), in half points and at most 34 pt. Below 22 pt the dock
/// is squeezed: the open space keeps 22 and the others split the rest, 17.5 pt each with 12 spaces,
/// 13 with 16, 9 with 22.
///
/// Arc 1.171, measured 8 Nov 2026 (#252, 2x window captures, 4 and 12 spaces): a space with no
/// icon (Remove Icon) is an 8 pt dot. In a squeezed dock every space but the open one is a 4 pt
/// dot, emoji spaces too; the open one keeps its emoji, or its 8 pt dot.
///
/// Arc 1.171, measured 10 Nov 2026 (#252, 12 spaces, light and dark): hovering a squeezed dot hands
/// the wide cell to that space, which shows its icon (an icon-less space its 8 pt dot) at full ink,
/// while the open space shrinks to a 4 pt dot in the others' ink. No hover fill. Cells slide and
/// the icons trade places in about 0.2 s.
///
/// Arc 1.178.2, measured 22 Dec 2026 (#2429, 50 and 80 spaces, 300 and 210 pt sidebars): no cell is narrower than 8 pt.
/// A row that no longer fits is cut off where the room ends, before the + button. Opening a space scrolls it to the
/// middle, a sideways swipe over the row scrolls the row instead of switching spaces, and hovering doesn't move it.
///
/// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988, tronic1983's patch; not in Arc, off by
/// default): every space keeps its icon, drawn smaller in a narrower cell (`iconSize`), until the even share
/// drops under `narrowMinCellWidth`; only then does the dock squeeze into Arc's dots.
public enum SpaceDock {
    public static let cellWidth: CGFloat = 34
    public static let openCellWidth: CGFloat = 22
    /// The narrowest cell; more spaces than fit at this width overflow the room (`overflows`).
    public static let minCellWidth: CGFloat = 8
    public static let dotDiameter: CGFloat = 8
    public static let squeezedDotDiameter: CGFloat = 4
    /// The narrowest even share that still shows every icon in a narrow sidebar's dock (an 8 pt icon).
    public static let narrowMinCellWidth: CGFloat = 10
    /// An icon's size in Arc's cells, 22 pt and wider.
    public static let iconPointSize: CGFloat = 13

    /// How long a dragged tab rests on a space's icon before the sidebar switches to that space (#2320, item 24: "The
    /// 500 ms delay makes it easy to release before the Space opens", Arc "within 205 ms").
    ///
    /// Arc 1.178, measured 20 Dec 2026 from 60 fps frames of a recording against the pointer samples: the space came
    /// 0.17 to 0.27 s after the pointer reached the icon, with no sign before the slide. Arc shut down on 22 Dec 2026,
    /// so that is the last measurement of it. Cra waited 0.5 s, long enough to let go before the space opened.
    public static let dragSwitchDelay: TimeInterval = 0.2

    /// The dropped items a space takes: the ones it doesn't list yet, in their order. An item already there keeps its place.
    public static func taken<ID>(_ dropped: [ID], isInSpace: (ID) -> Bool) -> [ID] { dropped.filter { !isInSpace($0) } }

    /// An emoji's or symbol's size in a cell this wide: Arc's 13 pt from 18 pt of width, then three quarters
    /// of the width, never under 8 pt (a narrow sidebar's dock, Discussions #988).
    public static func iconSize(cellWidth w: CGFloat) -> CGFloat {
        min(iconPointSize, max(8, (w * 0.75).rounded(.down)))
    }

    /// Every space's even share of `room`, in half points and at most `cellWidth`.
    static func evenWidth(count: Int, room: CGFloat) -> CGFloat {
        min(cellWidth, floor(max(0, room) / CGFloat(count) * 2) / 2)
    }

    /// Whether `count` spaces in `room` points squeeze the dock. `narrow`: Settings' "Fit more in a narrow
    /// sidebar" is on.
    public static func isSqueezed(count: Int, room: CGFloat, narrow: Bool = false) -> Bool {
        count > 1 && evenWidth(count: count, room: room) < (narrow ? narrowMinCellWidth : openCellWidth)
    }

    /// The space that holds a squeezed dock's wide cell and shows its icon: the hovered one, else
    /// the open one (#252). Pass it as `open` to `widths` and `isOpen` to `mark`.
    public static func wide<ID: Equatable>(open: ID?, hovered: ID?) -> ID? {
        hovered ?? open
    }

    /// Whether a cell is lit: its icon at full strength, its dot in `dotAlpha`'s open ink. The open
    /// space is lit unless a hovered space has taken a squeezed dock's wide cell from it (#252).
    public static func isLit(isOpen: Bool, hovered: Bool, pressed: Bool, isWide: Bool, squeezed: Bool) -> Bool {
        hovered || pressed || (isOpen && (isWide || !squeezed))
    }

    /// Arc dims the departing icon and colors in its neighbor with the dragged page. Past an
    /// end (Library or New Space) there's no neighbor in the dock, so the open icon stays lit.
    public static func swipeInk(from index: Int, count: Int, offset: CGFloat) -> (neighbor: Int, progress: CGFloat)? {
        guard offset.isFinite, offset != 0, (0..<count).contains(index) else { return nil }
        let neighbor = index + (offset < 0 ? -1 : 1)
        guard (0..<count).contains(neighbor) else { return nil }
        return (neighbor, min(1, abs(offset)))
    }

    /// The cells' widths in order; `open` is the index of the space in the wide cell (`wide`), if
    /// it is in the dock.
    public static func widths(count: Int, open: Int?, room: CGFloat, narrow: Bool = false) -> [CGFloat] {
        guard count > 0 else { return [] }
        let even = evenWidth(count: count, room: room)
        guard isSqueezed(count: count, room: room, narrow: narrow) else { return Array(repeating: even, count: count) }
        let rest = max(minCellWidth, floor((max(0, room) - openCellWidth) / CGFloat(count - 1) * 2) / 2)
        return (0..<count).map { $0 == open ? openCellWidth : rest }
    }

    /// Whether the cells take more than `room`: the row is then cut off at both ends of it instead of running over the
    /// Library and + buttons (#2429).
    public static func overflows(_ widths: [CGFloat], room: CGFloat) -> Bool {
        widths.reduce(0, +) > max(0, room)
    }

    /// How far a row that overflows `room` is scrolled to have the cell at `index` in the middle, as far as the row's
    /// ends let it: where Arc puts a space as it opens. 0 for a row that fits.
    public static func scroll(centring index: Int, _ widths: [CGFloat], room: CGFloat) -> CGFloat {
        guard widths.indices.contains(index) else { return 0 }
        return scroll(to: widths[..<index].reduce(0, +) + (widths[index] - max(0, room)) / 2, widths, room: room)
    }

    /// `x`, kept between the ends of a row that overflows `room`. 0 for a row that fits.
    public static func scroll(to x: CGFloat, _ widths: [CGFloat], room: CGFloat) -> CGFloat {
        guard overflows(widths, room: room) else { return 0 }
        return min(max(0, x), widths.reduce(0, +) - max(0, room))
    }

    /// The dot's ink: black on a light space and white on a dark one, at this alpha. Arc 1.171
    /// (8 Nov 2026, over the sidebar's fill): the open space's dot 0.5 either way, the others 0.25
    /// on light and 0.18 on dark, squeezed or not.
    public static func dotAlpha(dark: Bool, lit: Bool) -> CGFloat {
        lit ? 0.5 : (dark ? 0.18 : 0.25)
    }

    /// What a space's cell draws. `isOpen`: the space holds the wide cell (`wide`), which is the
    /// open space unless another one is hovered.
    public static func mark(for icon: SpaceIcon, isOpen: Bool, squeezed: Bool) -> SpaceDockMark {
        if squeezed && !isOpen { return .dot(diameter: squeezedDotDiameter) }
        switch icon {
        case .emoji(let e): return .emoji(e)
        case .symbol(let s): return .symbol(s)
        case .image(let d): return .image(d)
        case .none: return .dot(diameter: dotDiameter)
        }
    }
}
