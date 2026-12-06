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
/// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988, tronic1983's patch; not in Arc, off by
/// default): every space keeps its icon, drawn smaller in a narrower cell (`iconSize`), until the even share
/// drops under `narrowMinCellWidth`; only then does the dock squeeze into Arc's dots.
public enum SpaceDock {
    public static let cellWidth: CGFloat = 34
    public static let openCellWidth: CGFloat = 22
    public static let dotDiameter: CGFloat = 8
    public static let squeezedDotDiameter: CGFloat = 4
    /// The narrowest even share that still shows every icon in a narrow sidebar's dock (an 8 pt icon).
    public static let narrowMinCellWidth: CGFloat = 10
    /// An icon's size in Arc's cells, 22 pt and wider.
    public static let iconPointSize: CGFloat = 13

    // MARK: Dots-only mode (Yab style: circular space-colored dots, hover reveals icon)

    public static let dotOnlyDiameter: CGFloat = 6
    public static let dotOnlyActiveDiameter: CGFloat = 8.5
    public static let dotOnlyHoverDiameter: CGFloat = 9.5
    public static let dotOnlyCellWidth: CGFloat = 16
    public static let dotOnlyExpandedCellWidth: CGFloat = 28
    public static let dotOnlyMinCellWidth: CGFloat = 8

    /// Continuous active weight in `[0, 1]` for `index` during a trackpad swipe (`swipe` in `[-1, 1]`).
    /// At rest (`swipe == 0`), the open space has weight `1` and every other space `0`.
    public static func activeWeight(index: Int, open: Int?, swipe: CGFloat, count: Int) -> CGFloat {
        guard let open, count > 0 else { return 0 }
        let continuous = min(max(CGFloat(open) + swipe, 0), CGFloat(count - 1))
        return max(0, 1 - abs(CGFloat(index) - continuous))
    }

    /// Cell widths in dots-only mode: compact circular dot cells, with the hovered space smoothly
    /// expanding to reveal its icon when it has one. Scales down proportionally if total exceeds `room`
    /// while guaranteeing the final sum never exceeds `room`.
    public static func dotOnlyWidths(count: Int, expanded: Int?, room: CGFloat) -> [CGFloat] {
        guard count > 0 else { return [] }
        let clampedRoom = max(0, room)
        let raw = (0..<count).map { i in
            i == expanded ? dotOnlyExpandedCellWidth : dotOnlyCellWidth
        }
        let total = raw.reduce(0, +)
        guard total > clampedRoom, total > 0 else { return raw }
        if let expanded, expanded >= 0, expanded < count, count > 1 {
            let otherMin = min(dotOnlyMinCellWidth, clampedRoom / CGFloat(count))
            let maxExpanded = max(otherMin, clampedRoom - CGFloat(count - 1) * otherMin)
            let scaledExpanded = dotOnlyExpandedCellWidth * (clampedRoom / total)
            let expandedW = min(dotOnlyExpandedCellWidth, max(otherMin, min(scaledExpanded, maxExpanded)))
            let rest = max(0, clampedRoom - expandedW) / CGFloat(count - 1)
            return (0..<count).map { $0 == expanded ? expandedW : rest }
        }
        return Array(repeating: clampedRoom / CGFloat(count), count: count)
    }

    /// What a cell draws in dots-only mode: hovering (or dragging a tab onto) a space with an icon
    /// reveals its icon; otherwise it draws a circular dot sized smoothly by `activeWeight`.
    public static func dotOnlyMark(for icon: SpaceIcon, activeWeight: CGFloat, hovered: Bool,
                                   pressed: Bool, targeted: Bool, cellWidth: CGFloat) -> SpaceDockMark {
        if hovered || targeted {
            switch icon {
            case .emoji(let e): return .emoji(e)
            case .symbol(let s): return .symbol(s)
            case .image(let d): return .image(d)
            case .none: break
            }
        }
        let fit = min(1, max(0.5, cellWidth / dotOnlyCellWidth))
        let pressScale: CGFloat = pressed ? 0.9 : 1
        let base = dotOnlyDiameter + (dotOnlyActiveDiameter - dotOnlyDiameter) * activeWeight
        let d = (hovered || targeted ? max(base, dotOnlyHoverDiameter) : base) * fit * pressScale
        return .dot(diameter: d)
    }

    /// The space's own theme color tuned for a crisp circular dot on the current sidebar.
    public static func dotColor(themeHex: String?, onDarkSidebar: Bool) -> RGB? {
        guard let themeHex, !themeHex.isEmpty else { return nil }
        return onDarkSidebar ? SpaceTheme.midTone(themeHex) : SpaceTheme.shaded(themeHex)
    }

    /// Ink alpha for a colored dot in dots-only mode: inactive dots stay soft so the active space stands out.
    public static func dotOnlyAlpha(activeWeight: CGFloat, hovered: Bool, pressed: Bool, targeted: Bool) -> CGFloat {
        if hovered || pressed || targeted { return 1.0 }
        return 0.52 + 0.48 * activeWeight
    }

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

    /// The cells' widths in order; `open` is the index of the space in the wide cell (`wide`), if
    /// it is in the dock.
    public static func widths(count: Int, open: Int?, room: CGFloat, narrow: Bool = false) -> [CGFloat] {
        guard count > 0 else { return [] }
        let even = evenWidth(count: count, room: room)
        guard isSqueezed(count: count, room: room, narrow: narrow) else { return Array(repeating: even, count: count) }
        let rest = max(4, floor((max(0, room) - openCellWidth) / CGFloat(count - 1) * 2) / 2)
        return (0..<count).map { $0 == open ? openCellWidth : rest }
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
