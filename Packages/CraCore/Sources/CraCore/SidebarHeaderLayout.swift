import Foundation

/// The sidebar header with the toolbar hidden, by sidebar width (issue #287). Arc 1.17x keeps
/// three layouts (`SidebarHeaderWidthLayout`: regular, compact, narrow); measured live on an
/// offline Arc over AX, 9 Nov 2026, from 274 pt down to its 164 pt minimum:
///
/// - 212 pt and wider: the sidebar toggle after the traffic lights, then ← → ↻ as 32 pt
///   boxes 2 pt apart, ending 6 pt from the sidebar's edge. The toggle moves left to stay 2 pt
///   clear of ← (Arc's x 77 → 74 at 214, 73 at 213, 72 at 212).
/// - 211 pt and narrower: no toggle; ← → and "More options" (•••) as 28 pt boxes with no gap,
///   ending 6 pt from the edge, centred on the same line. ••• turns into ✕ while its popover
///   (Reload ⌘R, Toggle Sidebar ⌘S) is open. Each of 213, 212, 211, 210 and 209 was opened
///   on its own (the resize snapping skips some widths during a drag).
///
/// With the toolbar shown the header holds only the toggle, which is 28 pt under 212. On a
/// Developer Mode page it holds toggle + ← → ↻ again (← at width − 107) and goes narrow
/// below 212 the same way, ← → ••• included.
public enum SidebarHeaderLayout {
    public static let narrowBelow: Double = 212
    public static let edgeInset: Double = 6

    public static func isNarrow(width: Double) -> Bool { width < narrowBelow }

    /// What the title row carries after the toggle (or in its place when narrow).
    public enum TitleRowButtons: Equatable {
        /// The toggle alone (28 pt when narrow).
        case toggleOnly
        /// ← → ↻, or ← → ••• when narrow.
        case navigation
        /// A Developer Mode page's ← → ↻⌄ (#1544).
        case developer
    }

    /// ← → ↻ stand in the title row only while the page has no bar of its own: with the toolbar hidden, a split's panes
    /// still carry a bar each with ← → (↻ on the focused one), so the row keeps only the toggle, as with the toolbar
    /// shown. The address field stays (Arc 1.177, offline over AX, 16 Dec 2026, #1796). A Developer Mode page keeps
    /// its row whatever the toolbar does (#1544); in a split that row was not measured, and it stays.
    public static func titleRowButtons(toolbarShown: Bool, splitShown: Bool, developerMode: Bool) -> TitleRowButtons {
        if developerMode { return .developer }
        return toolbarShown || splitShown ? .toggleOnly : .navigation
    }

    /// A narrow sidebar's ← → ••• sit this far in, docked or floating, 2 pt nearer the edge than Arc's docked 6 pt, so
    /// the row stays put when the sidebar floats (#1472). From Victor's 2x capture of Arc's floating sidebar beside
    /// Cra's (9 Dec 2026, #1400) Arc's ← starts 3 pt right of Cra's. By eye, 3 and 4.5 pt in read too far right, 5 and
    /// 5.5 pt a little too far left (10 Dec 2026).
    public static let narrowEdgeInset: Double = 4

    /// The nav buttons' boxes, left to right (← → ↻, or ← → ••• when narrow): x and size.
    public static func navButtons(width: Double) -> [(x: Double, size: Double)] {
        let narrow = isNarrow(width: width)
        let size = narrow ? 28.0 : 32.0, gap = narrow ? 0.0 : 2.0
        let inset = narrow ? narrowEdgeInset : edgeInset
        let first = width - inset - 3 * size - 2 * gap
        return (0..<3).map { (first + Double($0) * (size + gap), size) }
    }

    /// How far Arc's title-row hover boxes sit above the traffic lights' centre, in points, with the glyph dropped back by the
    /// same amount so it stays on the lights (#876). From @giladgd's pixel-aligned captures (#942, 1 px = 1 pt): the
    /// lights fill y 18..31, every box in Developer Mode's row (toggle, ← → ⌄) y 8..39, its glyph y 18..31 (#1730).
    public static let titleRowBoxRaise: Double = 1

    /// The sidebar toggle's 32 pt box in a window, from the window's edge: its 18 pt glyph is then at 84–102 pt, where
    /// Arc 1.178.2 draws it (centre 93.25, lights 20/43/66; docs/arc-reverse-engineering.md). Cra's box was at 79, the
    /// glyph 2 pt right (#2206, measured at 2x on window captures and on @giladgd's pixel-aligned pair at 1x).
    public static let toggleAfterLights: Double = 77

    /// How far the toggle's glyph drops in its raised box (`titleRowBox`): half a point, so its ink centres on the
    /// lights as Arc's does (Arc's glyph ink y 16.5–30.5 at 2x beside lights centred at 23.75; with the full 1 pt drop
    /// Cra's sat at 17.5–31, half a point low, #2206).
    public static let toggleGlyphDrop: Double = 0.5

    /// A title-row box's top (in a flipped header) for a box `height` tall on a row whose lights are centred at `centre`.
    public static func titleRowBox(centre: Double, height: Double) -> (y: Double, glyphDrop: Double) {
        (centre - titleRowBoxRaise - height / 2, titleRowBoxRaise)
    }

    /// A Developer Mode site's title row (← → ↻ ⌄), every box 32 pt tall.
    public static let developerButtonHeight: Double = 32

    /// A Developer Mode site's ← → ↻ ⌄ with the row not narrow: x and width, left to right. Arc's, from pixel-aligned
    /// captures of Arc and Cra (#1730, from #942): ← and → are the toggle's 32 pt squares 2 pt apart, ← at width − 107;
    /// ↻ and ⌄ are one split button 2 pt after →, ↻ 19 pt and ⌄ 14 pt, ending `edgeInset` from the edge.
    public static func developerButtons(width: Double) -> [(x: Double, width: Double)] {
        let chevron = 14.0, reload = 19.0, square = 32.0, gap = 2.0
        let chevronX = width - edgeInset - chevron
        let reloadX = chevronX - reload
        let forwardX = reloadX - gap - square
        let backX = forwardX - gap - square
        return [(backX, square), (forwardX, square), (reloadX, reload), (chevronX, chevron)]
    }

    /// How far a header button takes clicks and hover past its drawn 32 pt box, left and right: half of the 2 pt
    /// gap Arc leaves between them, so the pointer moving from one to the next is always over one (#818). Nothing
    /// draws there; the 28 pt narrow boxes touch already and take none.
    public static let hitOutset: Double = 1

    /// The horizontal stretches the regular layout's buttons take clicks over (toggle, ←, →, ↻), with `hitOutset`.
    public static func hitSpans(width: Double, afterLights: Double, developer: Bool = false) -> [ClosedRange<Double>] {
        let toggle = toggleX(width: width, afterLights: afterLights, developer: developer)
        return ([(toggle, 32.0)] + navButtons(width: width).map { ($0.x, $0.size) }).map { ($0.0 - hitOutset)...($0.0 + $0.1 + hitOutset) }
    }

    /// The toggle's x in the regular layout: right after the traffic lights (`afterLights`),
    /// or further left when ← comes within 2 pt of it. On a Developer Mode page Arc's ← sits
    /// 1 pt further left (Arc: 71 beside ← at 105 for 212 pt).
    public static func toggleX(width: Double, afterLights: Double, developer: Bool = false, toggleSize: Double = 32) -> Double {
        let back = developer ? width - 107 : navButtons(width: width)[0].x
        return min(afterLights, back - 2 - toggleSize)
    }
}

/// The popover under the narrow header's ••• (Arc 1.17x, 1x window capture, 9 Nov 2026).
public enum SidebarMoreMenu {
    public static let width: Double = 200
    public static let rowHeight: Double = 40
    /// Padding around the rows; also the highlight's inset from the panel's sides.
    public static let inset: Double = 8
    public static let cornerRadius: Double = 12
    public static let highlightRadius: Double = 8
    public static let arrowHeight: Double = 6
    public static let arrowWidth: Double = 12
    /// The arrow's tip sits this far under the button's bottom edge.
    public static let arrowGap: Double = 10
    /// Icon centre, title start and the shortcut's trailing edge, from the panel's sides.
    public static let iconCentre: Double = 27.5
    public static let titleX: Double = 50.5
    public static let shortcutTrailing: Double = 21

    /// The least room between a title and its shortcut. Arc's longest row, Force Reload ⇧ ⌘ R, has just this much at 200 pt.
    public static let shortcutGap: Double = 5

    /// Keep the 200 pt panel unless a translated title and its own shortcut need more room.
    public static func width(for rows: [(title: Double, shortcut: Double)]) -> Double {
        rows.reduce(width) { widest, row in
            let keys = row.shortcut > 0 ? shortcutGap + ceil(row.shortcut) : 0
            return max(widest, ceil(titleX + row.title) + keys + shortcutTrailing)
        }
    }

    /// Keep a wider menu in the window when it fits, with the arrow still under the button.
    public static func placement(button: CGRect, size: CGSize, window: CGRect, screen: CGRect) -> (origin: CGPoint, arrowX: CGFloat) {
        let visible = window.intersection(screen)
        let bounds = visible.width >= size.width ? visible : screen
        let x = max(bounds.minX, min((button.midX - size.width / 2).rounded(), bounds.maxX - size.width))
        let margin = cornerRadius + arrowWidth / 2
        let arrowX = min(max(button.midX - x, margin), size.width - margin)
        return (CGPoint(x: x, y: button.minY - arrowGap - size.height), arrowX)
    }

    public static func height(rows: Int) -> Double { 2 * inset + Double(rows) * rowHeight }

    /// One row: the key action it runs (its shortcut is the registry's), Arc's title for it, and whether it needs a page
    /// (dimmed with no tab, as Arc's Reload is).
    public struct Row: Equatable, Sendable {
        public let action: String
        public let title: String
        public let needsTab: Bool
    }

    /// The rows, top to bottom. Reload and Toggle Sidebar (Arc 1.17x, 9 Nov 2026); on a Developer Mode page Force Reload
    /// ⇧⌘R and Clear Cookies between them (the reporter's Arc screenshot, Discussion #1336).
    public static func rows(developerMode: Bool) -> [Row] {
        let reload = Row(action: "reload", title: L10n.tr("Reload"), needsTab: true)
        let toggle = Row(action: "toggleSidebar", title: L10n.tr("Toggle Sidebar"), needsTab: false)
        guard developerMode else { return [reload, toggle] }
        return [reload, Row(action: "hardReload", title: L10n.tr("Force Reload"), needsTab: true),
                Row(action: "clearCookies", title: L10n.tr("Clear Cookies"), needsTab: true), toggle]
    }

    /// The panel's fill: black with 15 % of the theme's shadedDark, half the tooltip's 30 %
    /// (Arc's yellow "Lab" theme: shadedDark (111, 86, −20) → (17, 13, 0) measured).
    public static func fill(shadedDark ink: RGB) -> RGB {
        clamped(RGB.black.mixed(with: ink, 0.15))
    }

    /// The hovered row: the fill with 41 % of shadedDark over it, then 13 % white
    /// (measured (81, 70, 26) on the same theme).
    public static func highlight(shadedDark ink: RGB) -> RGB {
        clamped(RGB.black.mixed(with: ink, 0.15).mixed(with: ink, 0.41).mixed(with: .white, 0.13))
    }

    /// The menu's colours (#822). It is Arc's ArcMenu, the + menu's (the same measured fill and hover on both spaces):
    /// in Light mode the space's light palette with black titles (ArcMenuTones), in Dark mode the tones measured above,
    /// white titles and shortcuts at white 30 %.
    public static func tones(theme: SpaceTheme, dark: Bool) -> ArcMenuTones {
        guard dark else { return ArcMenuTones(theme: theme, dark: false) }
        let ink = theme.shadedDark
        return ArcMenuTones(fill: fill(shadedDark: ink), hover: highlight(shadedDark: ink), separator: highlight(shadedDark: ink),
                            shortcut: RGB(1, 1, 1).mixed(with: fill(shadedDark: ink), 0.7))
    }

    private static func clamped(_ c: RGB) -> RGB {
        RGB(min(max(c.r, 0), 1), min(max(c.g, 0), 1), min(max(c.b, 0), 1))
    }
}
