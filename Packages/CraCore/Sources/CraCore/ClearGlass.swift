import Foundation

/// Settings ▸ Design ▸ Sidebar ▸ Selected tab glow adds a half-point hairline and an outer glow to the open tab.
/// The row keeps the space palette's selected fill with or without sidebar translucency. Off is Arc's row.
public enum SelectedTabGlow: String, Codable, CaseIterable, Sendable {
    case off, soft, full

    public var title: String {
        switch self {
        case .off: L10n.tr("Off")
        case .soft: L10n.tr("Soft")
        case .full: L10n.tr("Full")
        }
    }

    /// The glow's strength and reach against Full's.
    var opacityScale: Double { switch self { case .off: 0; case .soft: 0.45; case .full: 1 } }
    var radiusScale: Double { switch self { case .off: 0; case .soft: 0.6; case .full: 1 } }
}

/// How the open tab's row is drawn under Selected tab glow: what the app's row layers take (SidebarRowViews).
public struct SelectedTabLook: Equatable, Sendable {
    /// The hairline round the fill, `hairlineWidth` wide, a vertical gradient from its top edge to its bottom one.
    public var hairlineTop: ArcThemeData.Color
    public var hairlineBottom: ArcThemeData.Color
    /// The glow round the fill: its colour and strength, its Gaussian's σ in points (Core Animation's shadowRadius
    /// spreads as σ at these sizes, SidebarRowShadow), and how far below the row it sits.
    public var glow: ArcThemeData.Color
    public var glowRadius: Double
    public var glowDrop: Double

    public static let hairlineWidth = 0.5
    public static let glowDrop = 0.5

    /// The look for `mode` over a dark or light space; nil for Off, which leaves Arc's row as it was.
    public static func look(_ mode: SelectedTabGlow, dark: Bool) -> SelectedTabLook? {
        guard mode != .off else { return nil }
        let white = RGB(1, 1, 1), black = RGB(0, 0, 0)
        let glow = dark ? ArcThemeData.Color(white, 0.15 * mode.opacityScale) : ArcThemeData.Color(black, 0.12 * mode.opacityScale)
        return SelectedTabLook(
            hairlineTop: dark ? ArcThemeData.Color(white, 0.15) : ArcThemeData.Color(white, 0.98),
            hairlineBottom: dark ? ArcThemeData.Color(white, 0.15) : ArcThemeData.Color(black, 0.06),
            glow: glow,
            glowRadius: (dark ? 15 : 12.5) * mode.radiusScale,
            glowDrop: glowDrop)
    }

    /// How far outside the row the glow still shows, in points: its drop and four σ, where it fades to under half a
    /// level of 255. The layer that casts it is masked to what lies outside the row out to here.
    public var reach: Double { glowDrop + 4 * glowRadius }
}

/// Settings ▸ Design ▸ Sidebar ▸ Liquid Glass sidebar controls ▸ Tinted or Clear (Clear is not in Arc). Tinted is Cra's
/// glass as it shipped: the sidebar's Favorites, address field and open tab behind Liquid Glass at Glass opacity, in
/// the tile's colour. Clear is a quieter glass (ClearGlass): clear Liquid Glass at half strength that only tints as the
/// pointer and the selection light it, a coloured ring and wash round the open favorite, and the tab rows left as rows.
public enum GlassStyle: String, Codable, CaseIterable, Sendable {
    case tinted, clear

    public var title: String {
        switch self {
        case .tinted: L10n.tr("Tinted")
        // Not the translation of Clear the button.
        case .clear: L10n.lookup(L10n.key("Clear glass"), english: "Clear")
        }
    }
}

/// Settings ▸ Design ▸ Sidebar ▸ Liquid Glass sidebar controls: one menu over the switch and its style (Off, Tinted,
/// Clear), so the style isn't a row of its own. Off keeps the style chosen, so turning the glass back on brings it back.
public enum GlassControlsChoice: String, CaseIterable, Sendable {
    case off, tinted, clear

    public var title: String {
        switch self {
        case .off: L10n.tr("Off")
        case .tinted: GlassStyle.tinted.title
        case .clear: GlassStyle.clear.title
        }
    }

    public init(_ settings: AppSettings) {
        if !settings.liquidGlassSidebarControls { self = .off }
        else { self = settings.glassStyle == .clear ? .clear : .tinted }
    }

    public func applied(to settings: AppSettings) -> AppSettings {
        var s = settings
        switch self {
        case .off: s.liquidGlassSidebarControls = false
        case .tinted: s.liquidGlassSidebarControls = true; s.glassStyle = .tinted
        case .clear: s.liquidGlassSidebarControls = true; s.glassStyle = .clear
        }
        return s
    }
}

/// Clear glass (GlassStyle.clear): what each control draws. The numbers are the look's own; the app only
/// applies them (SidebarControlGlass, the favorite tiles, ChromeBackground).
public enum ClearGlass {
    /// The NSGlassEffectView's alphaValue on every control: half strength, so the glass reads as a lens, not a pane.
    public static let controlStrength = 0.5
    /// The open favorite's ring, in points, drawn on the tile's edge.
    public static let ringWidth = 2.0

    /// A control's state, as the pointer and the selection light it.
    public enum State: Sendable, CaseIterable {
        /// Nothing on it.
        case rest
        /// Hovered (or one of several selected).
        case lit
        /// Pressed.
        case pressed
        /// The open favorite.
        case active

        /// How much more of the resting tint each state shows.
        var gain: Double {
            switch self {
            case .rest: 1
            case .lit: 2
            case .pressed: 3
            case .active: 6
            }
        }
    }

    /// A control's resting ink: a whisper of white over a dark space, of black over a light one.
    static func rest(dark: Bool) -> ArcThemeData.Color {
        dark ? ArcThemeData.Color(RGB(1, 1, 1), 0.10) : ArcThemeData.Color(RGB(0, 0, 0), 0.05)
    }

    /// The glass's tintColor for a control in `state`: the resting ink at 15 % of its alpha, times the state's gain.
    public static func controlTint(_ state: State, dark: Bool) -> ArcThemeData.Color {
        let r = rest(dark: dark)
        return ArcThemeData.Color(r.rgb, min(1, r.alpha * 0.15 * state.gain))
    }

    /// One layer of a glass's shadow, which falls only outside its shape.
    public struct Shadow: Equatable, Sendable {
        public var drop: Double
        public var radius: Double
        public var alpha: Double
    }

    /// Two tight shadows that set a glass off what is under it, scaled to its size; half as dark over a light space,
    /// where the full one read as a smudge.
    static func shadows(scale: Double, dark: Bool) -> [Shadow] {
        let light = dark ? 1.0 : 0.5
        return [Shadow(drop: 2 * scale, radius: 8 * scale, alpha: 0.10 * light),
                Shadow(drop: 1 * scale, radius: 2 * scale, alpha: 0.08 * light)]
    }

    /// A control's shadows (the address field, the favorites).
    public static func controlShadows(dark: Bool) -> [Shadow] { shadows(scale: 0.5, dark: dark) }

    /// Whether a favicon's main colour is colourful enough to lend the open tile its ring and wash; a grey or
    /// near-grey icon gets the neutral ring instead.
    public static func isColourful(_ hex: String?) -> Bool {
        guard let hex, let c = HexColor.components(hex) else { return false }
        return max(c.r, c.g, c.b) - min(c.r, c.g, c.b) >= 0.055
    }

    /// The open favorite's ring: the icon's main colour at 90 %, or white at 30 % for an icon without a colourful one.
    public static func ring(mainColor hex: String?) -> ArcThemeData.Color {
        guard isColourful(hex), let hex, let c = HexColor.components(hex) else { return ArcThemeData.Color(RGB(1, 1, 1), 0.3) }
        return ArcThemeData.Color(RGB(c.r, c.g, c.b), 0.9)
    }

    /// The wash of the icon's colour inside the open favorite's glass, clipped to the tile: the icon's mean colour at
    /// full brightness, lifted 35 % toward white, as strong as the colour is saturated (half again its chroma). Nil for a
    /// grey icon.
    public static func washColour(mean c: RGB) -> ArcThemeData.Color? {
        let top = max(c.r, c.g, c.b), chroma = top - min(c.r, c.g, c.b)
        guard top > 0, chroma > 0 else { return nil }
        func lift(_ v: Double) -> Double { let full = v / top; return full + (1 - full) * 0.35 }
        return ArcThemeData.Color(RGB(lift(c.r), lift(c.g), lift(c.b)), min(1, chroma * 1.5))
    }

    /// A favorite's own fill over its glass at rest (the open one's too): white at 10 % over a dark space, black at 5 %
    /// over a light one.
    public static func tileRest(dark: Bool) -> ArcThemeData.Color {
        dark ? ArcThemeData.Color(RGB(1, 1, 1), 0.10) : ArcThemeData.Color(RGB(0, 0, 0), 0.05)
    }

    /// A hovered favorite's wash over its glass (the open one takes none): white at 16 % over a dark space, 55 % over
    /// a light one.
    public static func tileHover(dark: Bool) -> ArcThemeData.Color { ArcThemeData.Color(RGB(1, 1, 1), dark ? 0.16 : 0.55) }

    /// The wash layer's own opacity.
    public static func washOpacity(dark: Bool) -> Double { dark ? 0.35 : 0.30 }

    /// The open favorite's ring for a colourful icon: the icon fitted within `iconSide` points, blurred with a Gaussian
    /// of σ `ringBlur` on a clear margin of `ringMargin`, spread over `ringSpread` times the tile round its middle, and
    /// shown only in the ring's band, so each side of the ring takes the colour of the icon's side.
    public static let iconSide = 32
    public static let ringBlur = 5.0
    public static let ringMargin = 15
    public static let ringSpread = 2.5

    /// The sheen over the open favorite: white at its top, gone 60 % of the way down.
    public static func sheenTop(dark: Bool) -> Double { dark ? 0.12 : 0.40 }
    public static let sheenEnd = 0.6
}

/// What a favorite's icon is, for its ring and wash under Clear glass: its opaque pixels' mean colour and how far they
/// lie from it on average. Colourful (`spread` ≥ 0.055) wears the blurred icon as its ring; any other the soft white one.
public struct TileIcon: Equatable, Sendable {
    public var mean: RGB
    public var spread: Double
    public var colourful: Bool { spread >= 0.055 }

    /// Straight-alpha pixels of the icon fitted within `ClearGlass.iconSide`; pixels under 97.5 % opaque don't count.
    /// Nil for an icon with none opaque.
    public static func classify(_ pixels: [(r: Double, g: Double, b: Double, a: Double)]) -> TileIcon? {
        let opaque = pixels.filter { $0.a >= 0.975 }
        guard !opaque.isEmpty else { return nil }
        let n = Double(opaque.count)
        let mean = opaque.reduce(RGB(0, 0, 0)) { RGB($0.r + $1.r / n, $0.g + $1.g / n, $0.b + $1.b / n) }
        let spread = opaque.reduce(0.0) { sum, p in
            let (dr, dg, db) = (p.r - mean.r, p.g - mean.g, p.b - mean.b)
            return sum + (dr * dr + dg * dg + db * db).squareRoot()
        } / n
        return TileIcon(mean: mean, spread: spread)
    }

    public init(mean: RGB, spread: Double) { self.mean = mean; self.spread = spread }
}

/// Selected tab glow's glide: when another tab opens, the open row's fill, hairline and glow slide from the row that
/// was open to the new one in 165 ms on a quick ease-out (cubic-bezier 0.23, 1, 0.32, 1), and a glide already under way
/// turns from where it has got to. Arc's selection jumps, so the glide comes only with the glow. It jumps as well when
/// the move is under a point, when the old row is off screen, while a drag, a space swipe or the list's own move is
/// under way, under Reduce Motion, and on a row that wears Liquid Glass (the glass is a view of its own and would stay).
public enum SelectionGlide {
    public static let duration: Double = 0.165
    /// The curve's two control points, as CSS and Core Animation take them.
    public static let controlPoints: (x1: Double, y1: Double, x2: Double, y2: Double) = (0.23, 1, 0.32, 1)
    /// A smaller move than this is drawn as a jump.
    public static let minimumTravel: CGFloat = 1

    /// What the list knows when the open row changes.
    public struct Moment: Sendable {
        public var glow: SelectedTabGlow
        /// The old row's fill where it is drawn now (mid-glide too), and the new row's, in the list's coordinates.
        public var from: CGRect?
        public var to: CGRect
        /// The part of the list on screen.
        public var shown: CGRect
        public var rowGlass = false
        public var dragging = false
        public var paging = false
        public var listMoving = false
        public var reduceMotion = false

        public init(glow: SelectedTabGlow, from: CGRect?, to: CGRect, shown: CGRect, rowGlass: Bool = false,
                    dragging: Bool = false, paging: Bool = false, listMoving: Bool = false, reduceMotion: Bool = false) {
            self.glow = glow; self.from = from; self.to = to; self.shown = shown; self.rowGlass = rowGlass
            self.dragging = dragging; self.paging = paging; self.listMoving = listMoving; self.reduceMotion = reduceMotion
        }
    }

    /// Where the glide starts, or nil when the fill jumps.
    public static func start(_ m: Moment) -> CGRect? {
        guard m.glow != .off, !m.rowGlass, !m.dragging, !m.paging, !m.listMoving, !m.reduceMotion,
              let from = m.from, from.intersects(m.shown), !m.to.isEmpty else { return nil }
        let travel = max(abs(from.minX - m.to.minX), abs(from.minY - m.to.minY),
                         abs(from.width - m.to.width), abs(from.height - m.to.height))
        return travel >= minimumTravel ? from : nil
    }

    /// The move that puts a fill drawn at `to` where `from` is: a translation of its middle and a scale of its size about
    /// its middle, as a layer's transform takes them.
    public static func offset(from: CGRect, to: CGRect) -> (dx: CGFloat, dy: CGFloat, sx: CGFloat, sy: CGFloat) {
        (from.midX - to.midX, from.midY - to.midY,
         to.width > 0 ? from.width / to.width : 1, to.height > 0 ? from.height / to.height : 1)
    }

    /// The inverse of `offset`: where a fill drawn at `rect` shows under that move.
    public static func shown(_ rect: CGRect, dx: CGFloat, dy: CGFloat, sx: CGFloat, sy: CGFloat) -> CGRect {
        let w = rect.width * sx, h = rect.height * sy
        return CGRect(x: rect.midX + dx - w / 2, y: rect.midY + dy - h / 2, width: w, height: h)
    }

    /// How far along the curve the glide is at `t` of its time (0…1), for tests and readouts.
    public static func progress(at t: Double) -> Double {
        let (x1, y1, x2, y2) = controlPoints
        func bez(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        let t = min(max(t, 0), 1)
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if bez(mid, x1, x2) < t { lo = mid } else { hi = mid }
        }
        return bez((lo + hi) / 2, y1, y2)
    }
}

/// Where Selected tab glow fades out at the list's edges (GitHub #2102). The list draws only inside its scroll view,
/// which starts right under the space's name: the glow above the first tab (out to `SelectedTabLook.reach`, ~60 pt)
/// was cut there in a hard straight line. Under the name it goes on above the list
/// (`spill`), behind the name. At an edge with no such room, the bottom one or a list with no name over it, it fades from
/// full at the row's edge to nothing at the list's edge. All in one vertical axis, top down, in the row's coordinates.
public struct SelectedTabGlowFade: Equatable, Sendable {
    /// A fade: clear at `clear`, full at `full`.
    public struct Span: Equatable, Sendable {
        public var clear: Double
        public var full: Double
        public init(clear: Double, full: Double) { self.clear = clear; self.full = full }
    }

    public var top: Span?
    public var bottom: Span?

    public init(top: Span? = nil, bottom: Span? = nil) { self.top = top; self.bottom = bottom }

    /// The fades for a fill from `fillTop` to `fillBottom` whose glow reaches `reach` past it, in a list that shows
    /// from `visibleTop` to `visibleBottom`, with `room` over it. A row partly under an edge is cut by it as the row is,
    /// so it fades nothing on that side.
    public static func fade(fillTop: Double, fillBottom: Double, visibleTop: Double, visibleBottom: Double,
                            reach: Double, room: Double = 0) -> SelectedTabGlowFade {
        var f = SelectedTabGlowFade()
        if room < enoughRoom, visibleTop < fillTop, fillTop - reach < visibleTop { f.top = Span(clear: visibleTop, full: fillTop) }
        if visibleBottom > fillBottom, fillBottom + reach > visibleBottom { f.bottom = Span(clear: visibleBottom, full: fillBottom) }
        return f
    }

    /// The least room over the list for the glow to go on into: this far out it is under half a level of 255 on every
    /// space (the name of a Blank Window, the lowest, leaves 28.5 pt), so nothing shows where the room ends.
    public static let enoughRoom: Double = 28

    /// How strongly the glow goes on above the list's top edge, 0 to 1, with `room` points over the list that hold only
    /// the space's name. All of it while the whole row shows, and less as the row scrolls away under the edge.
    public static func spill(fillTop: Double, fillBottom: Double, visibleTop: Double, room: Double) -> Double {
        guard room >= enoughRoom, fillBottom > fillTop else { return 0 }
        return min(1, max(0, (fillBottom - visibleTop) / (fillBottom - fillTop)))
    }
}
